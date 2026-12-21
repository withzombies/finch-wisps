module ClusterTest exposing (suite)

{-| What a page does because there is more than one server: keep its edits until
all of them have them, and take back edits that turn out not to count.
-}

import Access exposing (Role(..))
import Connection
import Expect
import Protocol exposing (ClientMessage(..), ServerMessage(..))
import Session exposing (Session, Status(..))
import SessionTest exposing (begin, look, revision, text, type_, welcome)
import Test exposing (Test, describe, test)
import Text


suite : Test
suite =
    describe "More than one server"
        [ test "our edits stay until every server has them, and go to the next one" <|
            \_ ->
                let
                    typed =
                        begin "cat" |> typing 0 "a" |> typing 0 "b"

                    moved seen session =
                        Connection.received (heldBy 0 (( "seed", 1 ) :: seen)) session |> Tuple.second |> sent
                in
                Expect.equal
                    ( [ 1, 2 ], [ 2 ], [] )
                    ( moved [] typed, hear (Kept 1) typed |> seqs, moved [ ( "me", 2 ) ] typed )
        , test "a server that has an edit does not make it safe" <|
            \_ ->
                begin "cat"
                    |> typing 0 "a"
                    |> hear (heldBy 0 [ ( "seed", 1 ), ( "me", 1 ) ])
                    |> seqs
                    |> Expect.equal [ 1 ]
        , test "an edit made after losing access vanishes, the person hears why, and typing goes on" <|
            \_ ->
                let
                    typed =
                        begin "cat" |> typing 0 "a " |> typing 0 "b "

                    gone =
                        List.drop 1 typed.unconfirmed |> List.map (\op -> { op | void = True })

                    ruled =
                        hear (Ruled gone "Not kept.") typed |> look Nothing
                in
                Expect.all
                    [ text >> Expect.equal "a cat"
                    , .notice >> Expect.equal (Just "Not kept.")
                    , .screen >> .doc >> Text.voids >> Expect.equal [ ( "me", 2 ) ]
                    , typing 5 "s" >> Expect.all [ text >> Expect.equal "a cats", seqs >> Expect.equal [ 1, 2, 3 ] ]
                    ]
                    ruled
        , test "a verdict can be taken back" <|
            \_ ->
                let
                    typed =
                        begin "cat" |> typing 0 "a "

                    rule void =
                        hear (Ruled (List.map (\op -> { op | void = void }) typed.unconfirmed) "") >> look Nothing
                in
                typed |> rule True |> rule False |> text |> Expect.equal "a cat"
        , test "edits that come back without effect are explained" <|
            \_ ->
                let
                    typed =
                        begin "cat" |> typing 0 "a "
                in
                hear (Edited (List.map (\op -> { op | void = True }) typed.unconfirmed)) typed
                    |> .notice
                    |> Expect.notEqual Nothing
        , test "waiting is announced and then cleared" <|
            \_ ->
                let
                    told session =
                        ( session.waiting, session.notice /= Nothing )

                    held =
                        hear (Waiting True) (begin "cat")
                in
                Expect.equal ( ( True, True ), ( False, False ) ) ( told held, told (hear (Waiting False) held) )
        ]


typing : Int -> String -> Session -> Session
typing at letters session =
    type_ (revision session) at letters session


hear : ServerMessage -> Session -> Session
hear message session =
    Connection.received message session |> Tuple.first


seqs : Session -> List Int
seqs session =
    List.map .seq session.unconfirmed


heldBy : Int -> List ( String, Int ) -> ServerMessage
heldBy kept seen =
    case welcome Editor seen [] of
        Welcomed each ->
            Welcomed { each | kept = kept }

        same ->
            same


sent : List ClientMessage -> List Int
sent messages =
    List.concatMap
        (\message ->
            case message of
                Edit operations ->
                    List.map .seq operations

                _ ->
                    []
        )
        messages
