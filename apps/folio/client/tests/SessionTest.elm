module SessionTest exposing (begin, look, revision, suite, text, type_, welcome)

import Access exposing (Role(..))
import Connection
import Dict
import Expect
import Look exposing (Range)
import Operation exposing (Edge(..), Operation)
import Protocol exposing (ClientMessage(..), ServerMessage(..))
import Rich exposing (Action(..))
import Session exposing (Session, Status(..))
import Test exposing (Test, describe, test)
import Text


other : String -> String -> List Operation
other target start =
    Text.empty |> Text.edit "seed" start |> Tuple.first |> Text.edit "other" target |> Tuple.second


welcome : Role -> List ( String, Int ) -> List Operation -> ServerMessage
welcome role seen operations =
    Welcomed
        { identity = { site = "me", key = "k" }
        , role = role
        , version = Dict.fromList seen
        , kept = Dict.fromList seen |> Dict.get "me" |> Maybe.withDefault 0
        , operations = operations
        , people = Dict.empty
        , present = []
        }


begin : String -> Session
begin start =
    Connection.received (welcome Editor [ ( "seed", 1 ) ] (Text.edit "seed" start Text.empty |> Tuple.second)) Session.init
        |> Tuple.first
        |> look Nothing


{-| The editor catches up and reports its selection.
-}
look : Maybe { anchor : Int, head : Int } -> Session -> Session
look place session =
    Session.selected session.screen.revision place session |> Tuple.first


revision : Session -> Int
revision session =
    session.screen.revision


type_ : Int -> Int -> String -> Session -> Session
type_ shown at letters session =
    Session.perform 0 (Just ( shown, Range at at )) (Insert letters) session |> Tuple.first


text : Session -> String
text session =
    String.concat (List.map .text session.screen.drawing.pieces)


suite : Test
suite =
    describe "Session"
        [ test "a remote edit not yet drawn survives the next keystrokes" <|
            \_ ->
                let
                    shown =
                        begin "cat"
                in
                Connection.received (Edited (other "a dog, cat" "cat")) shown
                    |> Tuple.first
                    |> type_ (revision shown) 0 "b"
                    |> type_ (revision shown) 1 "i"
                    |> type_ (revision shown) 5 "s"
                    |> (\session -> ( text session, List.sort (String.words (text session)) ))
                    |> Tuple.second
                    |> Expect.equal (List.sort [ "a", "dog,", "bicats" ])
        , test "deleting what was on screen spares what arrived meanwhile" <|
            \_ ->
                let
                    shown =
                        begin "cat"
                in
                Connection.received (Edited (other "caXt" "cat")) shown
                    |> Tuple.first
                    |> Session.perform 0 (Just ( revision shown, Range 0 3 )) Remove
                    |> Tuple.first
                    |> text
                    |> Expect.equal "X"
        , test "revisions the editor never reported do not pile up" <|
            \_ ->
                let
                    more letters =
                        List.range 1 letters
                            |> List.foldl (\_ ( doc, all ) -> Text.edit "other" (Text.toString doc ++ "x") doc |> Tuple.mapSecond (\ops -> all ++ [ ops ])) ( Text.empty, [] )
                            |> Tuple.second

                    after =
                        List.foldl (\ops session -> Connection.received (Edited ops) session |> Tuple.first) (begin "") (more 50)
                in
                Expect.all
                    [ \session -> Dict.size session.screen.shown |> Expect.atMost 2
                    , \session -> look Nothing session |> text |> Expect.equal (String.repeat 50 "x")
                    ]
                    after
        , test "the selection keeps its place beside other people's edits" <|
            \_ ->
                begin "cat"
                    |> look (Just { anchor = 3, head = 3 })
                    |> Connection.received (Edited (other "a cat" "cat"))
                    |> Tuple.first
                    |> look Nothing
                    |> Session.positions
                    |> Expect.equal (Just { anchor = 5, head = 5 })
        , test "offline edits are sent once after reconnecting" <|
            \_ ->
                let
                    start =
                        begin "cat"

                    ( offline, quiet ) =
                        Connection.disconnected start |> Session.perform 0 (Just ( revision start, Range 3 3 )) (Insert "s")

                    resend seen =
                        Connection.received (welcome Editor seen []) offline |> Tuple.second |> List.filter isEdit
                in
                Expect.equal
                    ( [], [ Edit offline.unconfirmed ], [] )
                    ( quiet, resend [ ( "seed", 1 ) ], resend [ ( "seed", 1 ), ( "me", 1 ) ] )
        , test "someone demoted while offline is told, and nothing forbidden is sent" <|
            \_ ->
                let
                    ( after, messages ) =
                        Connection.disconnected (begin "cat")
                            |> type_ 1 3 "s"
                            |> Connection.received (welcome Viewer [ ( "seed", 1 ) ] [])
                in
                case after.status of
                    Stopped _ ->
                        Expect.equal ( "cats", [] ) ( text after, messages )

                    _ ->
                        Expect.fail "should have stopped"
        , test "an edit that crosses a change of access is dropped and the text is fetched again" <|
            \_ ->
                let
                    start =
                        begin "cat"

                    typed =
                        type_ (revision start) 3 "s" start

                    step message session =
                        Connection.received message session |> Tuple.first
                in
                typed
                    |> step (AccessChanged Viewer)
                    |> (Connection.refused 4409 "you may not make that change" >> Tuple.first)
                    |> Connection.disconnected
                    |> step (welcome Viewer [ ( "seed", 1 ) ] (Text.edit "seed" "cat" Text.empty |> Tuple.second))
                    |> (\session -> ( text session, session.status, Session.canEdit session ))
                    |> Expect.equal ( "cat", Live, False )
        , test "losing the document stops the page, whatever it was doing" <|
            \_ ->
                begin "cat"
                    |> (Connection.received (AccessChanged Commenter) >> Tuple.first)
                    |> (Connection.refused 4403 "you no longer have access to this document" >> Tuple.first)
                    |> (\session -> ( text session, session.status ))
                    |> Expect.equal ( "cat", Stopped "you no longer have access to this document" )
        , test "a viewer cannot change anything" <|
            \_ ->
                Connection.received (AccessChanged Viewer) (begin "cat")
                    |> Tuple.first
                    |> type_ 1 0 "x"
                    |> text
                    |> Expect.equal "cat"
        , test "bold chosen with only a caret applies to what is typed next" <|
            \_ ->
                begin "cat"
                    |> look (Just { anchor = 3, head = 3 })
                    |> Session.perform 0 Nothing (Toggle "bold")
                    |> Tuple.first
                    |> type_ 1 3 "s"
                    |> (.screen >> .drawing >> .pieces)
                    |> List.map (\piece -> ( piece.text, Dict.keys piece.attributes ))
                    |> Expect.equal [ ( "cat", [] ), ( "s", [ "bold" ] ) ]
        ]


isEdit : ClientMessage -> Bool
isEdit message =
    case message of
        Edit _ ->
            True

        _ ->
            False
