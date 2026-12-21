module SuggestSessionTest exposing (suite)

{-| Suggesting in a whole session: what is sent, and what happens when a
suggestion was settled meanwhile.
-}

import Access exposing (Role(..))
import Connection
import Decide exposing (Verdict(..))
import Dict
import Expect
import Look exposing (Range)
import Operation exposing (Operation)
import Proposed
import Protocol exposing (ClientMessage(..), ServerMessage(..))
import Rewind
import Rich exposing (Action(..))
import Session exposing (Session, Status(..))
import Suggest
import Suggest.Mark
import Suggestions
import Test exposing (Test, describe, test)
import Text exposing (Text)


seed : ( Text, List Operation )
seed =
    Text.edit "seed" "some words" Text.empty


welcome : Role -> List Operation -> Session -> Session
welcome role operations session =
    Connection.received
        (Welcomed
            { identity = { site = "me", key = "k" }
            , role = role
            , version = Dict.singleton "seed" 1
            , kept = 0
            , operations = operations
            , people = Dict.empty
            , present = []
            }
        )
        session
        |> Tuple.first
        |> look


look : Session -> Session
look session =
    Session.selected session.screen.revision (Just { anchor = 0, head = 0 }) session |> Tuple.first


begin : Role -> Session
begin role =
    welcome role (Tuple.second seed) Session.init


act : Float -> Range -> Action -> Session -> ( Session, List ClientMessage )
act at range action session =
    Session.perform at (Just ( session.screen.revision, range )) action session |> Tuple.mapFirst look


sent : List ClientMessage -> List Operation
sent =
    List.concatMap
        (\message ->
            case message of
                Edit operations ->
                    operations

                _ ->
                    []
        )


accepting : Session -> Session
accepting session =
    let
        ( _, operations ) =
            Decide.decide "ed" Accepted (always True) session.screen.doc
    in
    Connection.received (Edited operations) session |> Tuple.first |> look


suite : Test
suite =
    describe "Suggesting in a session"
        [ test "a commenter's typing is a suggestion that the server would take" <|
            \_ ->
                let
                    ( session, messages ) =
                        act 0 (Range 0 4) (Insert "all") (begin Commenter)
                in
                Expect.all
                    [ \_ -> Proposed.lawful Commenter (Suggest.Mark.mine session) session.screen.doc (sent messages) |> Expect.equal True
                    , \_ ->
                        Suggestions.list session.screen.drawing session.screen.doc
                            |> List.map Suggestions.summary
                            |> Expect.equal [ [ ( "Replace", "some" ), ( "with", "all" ) ] ]
                    ]
                    ()
        , test "a viewer's typing does nothing" <|
            \_ -> act 0 (Range 0 4) (Insert "all") (begin Viewer) |> Tuple.second |> sent |> Expect.equal []
        , test "undoing twice never ends a claim on text that came back" <|
            \_ ->
                let
                    before =
                        begin Commenter
                            |> act 0 (Range 0 0) (SetLink (Just "https://x.test/"))
                            |> Tuple.first
                            |> act 5000 (Range 1 2) (Insert "a")
                            |> Tuple.first
                            |> accepting
                            |> Rewind.undo
                            |> Tuple.first
                            |> look
                            |> act 10000 (Range 0 0) (Insert "a")
                            |> Tuple.first

                    ( after, messages ) =
                        Rewind.undo before
                in
                Proposed.lawful Commenter (Suggest.Mark.mine after) after.screen.doc (sent messages) |> Expect.equal True
        , test "too much to suggest at once is said, not half done" <|
            \_ ->
                let
                    -- Typed backwards, no two characters are neighbours by id.
                    ( _, scattered ) =
                        List.foldl
                            (\_ ( doc, done ) -> Text.splice "seed" { position = 0, removed = 0, inserted = "z" } doc |> Tuple.mapSecond (\more -> more ++ done))
                            ( Text.empty, [] )
                            (List.range 0 (Suggest.limit + 1))

                    ( session, messages ) =
                        welcome Commenter (List.reverse scattered) Session.init |> act 0 (Range 0 (Suggest.limit + 1)) Remove
                in
                Expect.equal ( [], True ) ( sent messages, session.notice /= Nothing )
        , test "suggestions made offline are sent on return" <|
            \_ ->
                begin Commenter
                    |> Connection.disconnected
                    |> act 0 (Range 0 0) (Insert "x")
                    |> Tuple.first
                    |> welcome Commenter []
                    |> .status
                    |> isStopped
                    |> Expect.equal False
        , test "taking back offline what was accepted meanwhile stops rather than showing it as saved" <|
            \_ ->
                let
                    typed =
                        begin Commenter |> act 0 (Range 0 0) (Insert "x") |> Tuple.first

                    ( _, accepted ) =
                        Decide.decide "ed" Accepted (always True) typed.screen.doc

                    -- The insertion has arrived. Its removal has not.
                    offline =
                        { typed | unconfirmed = [] } |> Connection.disconnected |> act 5000 (Range 0 1) Remove |> Tuple.first
                in
                welcome Commenter accepted offline |> .status |> isStopped |> Expect.equal True
        ]


isStopped : Status -> Bool
isStopped status =
    case status of
        Stopped _ ->
            True

        _ ->
            False
