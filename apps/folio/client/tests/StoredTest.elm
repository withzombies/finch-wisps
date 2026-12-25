module StoredTest exposing (suite)

import Access exposing (Role(..))
import Connection
import Dict
import Expect
import Look exposing (Range)
import Operation exposing (Operation)
import Protocol exposing (ServerMessage(..))
import Rich exposing (Action(..))
import Session exposing (Session, Status(..))
import Session.Stored as Stored
import Test exposing (Test, describe, test)
import Text


{-| A session that has written "cats", one letter an edit.
-}
wrote : Session
wrote =
    List.foldl write (receive (welcome []) Session.init) [ "c", "a", "t", "s" ]


write : String -> Session -> Session
write letters session =
    let
        end =
            session.screen.drawing.size
    in
    Session.perform 0 (Just ( session.screen.revision, Range end end )) (Insert letters) session
        |> Tuple.first
        |> (\after -> Session.selected after.screen.revision Nothing after |> Tuple.first)


receive : ServerMessage -> Session -> Session
receive message session =
    Connection.received message session |> Tuple.first


welcome : List Operation -> ServerMessage
welcome operations =
    Welcomed { identity = me, role = Editor, version = Dict.empty, kept = 0, operations = operations, people = Dict.empty, present = [] }


me : { site : String, key : String }
me =
    { site = "me", key = "k" }


copyOf : String -> { identity : Maybe Protocol.Identity, role : Role, people : Dict.Dict String Access.Person, operations : List Operation }
copyOf words =
    { identity = Just { site = "spare", key = "k" }, role = Editor, people = Dict.empty, operations = Text.edit "seed" words Text.empty |> Tuple.second }


voided : { a | operations : List Operation } -> { a | operations : List Operation }
voided copy =
    { copy | operations = List.map (\op -> { op | void = True }) copy.operations }


written : Session -> String
written session =
    String.concat (List.map .text session.screen.drawing.pieces)


suite : Test
suite =
    describe "Session.Stored"
        [ test "nothing is unsaved before anything is written" <|
            \_ -> Stored.unsaved (receive (welcome []) Session.init) |> Expect.equal False
        , test "an edit is unsaved until it is stored here" <|
            \_ ->
                List.map (\seq -> Stored.unsaved (Stored.stored "me" seq wrote)) [ 0, 3, 4 ]
                    |> Expect.equal [ True, True, False ]
        , test "or until the server has it" <|
            \_ ->
                List.map (\seq -> Stored.unsaved (receive (Saved seq) wrote)) [ 0, 3, 4 ]
                    |> Expect.equal [ True, True, False ]
        , test "what was stored under another site name does not count" <|
            \_ -> Stored.unsaved (Stored.stored "older" 9 wrote) |> Expect.equal True
        , test "late news does not undo what was stored" <|
            \_ -> wrote |> Stored.stored "me" 4 |> Stored.stored "me" 2 |> Stored.unsaved |> Expect.equal False
        , test "an edit is held until every server has it" <|
            \_ ->
                [ Stored.stored "me" 4, receive (Saved 4), receive (Kept 3) ]
                    |> List.map (\step -> List.length (step wrote).unconfirmed)
                    |> Expect.equal [ 4, 4, 1 ]
        , test "stored edits are still unsent" <|
            \_ -> [ Stored.stored "me" 4, receive (Saved 4) ] |> List.map (\step -> Stored.unsent (step wrote)) |> Expect.equal [ True, False ]
        , test "what a page starts from shows once the server has agreed" <|
            \_ ->
                let
                    begun =
                        Connection.begun (copyOf "cats").operations Session.init
                in
                [ begun, receive (welcome []) begun ] |> List.map written |> Expect.equal [ "", "cats" ]
        , test "and says what it has" <|
            \_ ->
                Connection.begun (copyOf "cats").operations Session.init
                    |> Connection.opened
                    |> Tuple.second
                    |> Expect.equal [ Protocol.Hello Nothing (Dict.singleton "seed" 1) [] ]
        , test "a verdict that changed since counts, though it comes before the welcome" <|
            \_ ->
                Connection.begun (copyOf "cats").operations Session.init
                    |> receive (Ruled (voided (copyOf "cats")).operations "")
                    |> receive (welcome [])
                    |> written
                    |> Expect.equal ""
        , test "the parts of a long history show together, in any order they build on" <|
            \_ ->
                let
                    ( one, first ) =
                        Text.edit "seed" "cats" Text.empty

                    parts =
                        receive (Edited first) Session.init |> receive (Edited (Text.edit "seed" "cats and dogs" one |> Tuple.second))
                in
                [ parts, receive (welcome []) parts ] |> List.map written |> Expect.equal [ "", "cats and dogs" ]
        , test "and a verdict on one of them does not overtake it" <|
            \_ ->
                receive (Edited (copyOf "cats").operations) Session.init
                    |> receive (Ruled (voided (copyOf "cats")).operations "")
                    |> receive (welcome [])
                    |> written
                    |> Expect.equal ""
        , test "parts of a connection that broke are not kept, since the next one sends them again" <|
            \_ -> receive (Edited (copyOf "cats").operations) Session.init |> Connection.disconnected |> .early |> Expect.equal []
        , test "a copy knows which edits had stopped counting" <|
            \_ ->
                Stored.recalled (voided (copyOf "cat")) Session.init |> written |> Expect.equal ""
        , test "a stored copy can be read and edited without a connection" <|
            \_ ->
                Stored.recalled (copyOf "cat") Session.init
                    |> (\session -> ( session.status, written session, written (write "s" session) ))
                    |> Expect.equal ( Offline, "cat", "cats" )
        , test "a copy that comes after the server's own is ignored" <|
            \_ -> Stored.recalled (copyOf "old") wrote |> Expect.equal wrote
        ]
