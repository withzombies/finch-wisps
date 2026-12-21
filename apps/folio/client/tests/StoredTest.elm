module StoredTest exposing (suite)

import Access exposing (Role(..))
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
    Session.received message session |> Tuple.first


welcome : List Operation -> ServerMessage
welcome operations =
    Welcomed { identity = me, role = Editor, version = Dict.empty, operations = operations, people = Dict.empty, present = [] }


me : { site : String, key : String }
me =
    { site = "me", key = "k" }


copyOf : String -> { identity : Maybe Protocol.Identity, role : Role, people : Dict.Dict String Access.Person, operations : List Operation }
copyOf words =
    { identity = Just { site = "spare", key = "k" }, role = Editor, people = Dict.empty, operations = Text.edit "seed" words Text.empty |> Tuple.second }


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
                List.map (\seq -> Stored.unsaved (Stored.kept "me" seq wrote)) [ 0, 3, 4 ]
                    |> Expect.equal [ True, True, False ]
        , test "or until the server has it" <|
            \_ ->
                List.map (\seq -> Stored.unsaved (receive (Saved seq) wrote)) [ 0, 3, 4 ]
                    |> Expect.equal [ True, True, False ]
        , test "what was stored under another site name does not count" <|
            \_ -> Stored.unsaved (Stored.kept "older" 9 wrote) |> Expect.equal True
        , test "late news does not undo what was stored" <|
            \_ -> wrote |> Stored.kept "me" 4 |> Stored.kept "me" 2 |> Stored.unsaved |> Expect.equal False
        , test "an edit stored here is still sent again until the server has it" <|
            \_ -> List.length (Stored.kept "me" 4 wrote).unconfirmed |> Expect.equal 4
        , test "a stored copy can be read and edited without a connection" <|
            \_ ->
                Stored.recalled (copyOf "cat") Session.init
                    |> (\session -> ( session.status, written session, written (write "s" session) ))
                    |> Expect.equal ( Offline, "cat", "cats" )
        , test "a copy that comes after the server's own is ignored" <|
            \_ -> Stored.recalled (copyOf "old") wrote |> Expect.equal wrote
        ]
