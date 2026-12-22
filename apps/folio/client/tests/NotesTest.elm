module NotesTest exposing (suite)

{-| Footnotes, as commands leave them.
-}

import Access exposing (Role(..))
import Connection
import Decide exposing (Verdict(..))
import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Look exposing (Range)
import Notes
import Protocol exposing (ServerMessage(..))
import Rich exposing (Action(..))
import Session exposing (Session)
import Test exposing (Test, describe, fuzz2, test)
import Text exposing (Text)


begin : Role -> String -> Session
begin role words =
    let
        ( _, operations ) =
            Text.edit "seed" words Text.empty
    in
    Connection.received
        (Welcomed { identity = { site = "me", key = "k" }, role = role, version = Dict.singleton "seed" 1, kept = 0, operations = operations, people = Dict.empty, present = [] })
        Session.init
        |> Tuple.first
        |> look


look : Session -> Session
look session =
    Session.selected session.screen.revision (Just { anchor = 0, head = 0 }) session |> Tuple.first


act : ( Range, Action ) -> Session -> Session
act ( range, action ) session =
    let
        size =
            (Text.drawing session.screen.doc).size
    in
    Session.perform 1 (Just ( session.screen.revision, Range (min size range.from) (min size range.to) )) action session
        |> Tuple.first
        |> look


at : Int -> Range
at position =
    Range position position


{-| The text with brackets for the marks of notes, and `!` for one on its own.
-}
view : Text -> String
view doc =
    let
        drawing =
            Text.drawing doc

        all =
            Notes.notes drawing
    in
    Text.toString doc
        |> String.toList
        |> List.indexedMap
            (\index char ->
                if char == '\u{2028}' then
                    '/'

                else if char /= '￼' then
                    char

                else if List.any (\note -> note.from == index) all then
                    '['

                else if List.any (\note -> note.to - 1 == index) all then
                    ']'

                else
                    '!'
            )
        |> String.fromList


run : List ( Range, Action ) -> String
run steps =
    List.foldl act (begin Editor "ab") steps |> .screen |> .doc |> view


noted : List ( Range, Action )
noted =
    [ ( at 1, InsertNote { atEnd = False } ), ( at 2, Insert "xyz" ) ]


pasted : Action
pasted =
    Paste
        { runs =
            [ { text = "p", attributes = Dict.empty }
            , { text = "￼", attributes = Dict.singleton "note" "q/open" }
            , { text = "n", attributes = Dict.empty }
            , { text = "￼", attributes = Dict.singleton "note" "q/close" }
            , { text = "\n", attributes = Dict.singleton "block" "h2" }
            , { text = "q", attributes = Dict.empty }
            ]
        , ending = Dict.empty
        }


stepFuzzer : Fuzzer ( Range, Action )
stepFuzzer =
    Fuzz.map3 (\from count action -> ( Range from (from + count), action ))
        (Fuzz.intRange 0 14)
        (Fuzz.oneOf [ Fuzz.constant 0, Fuzz.intRange 0 6 ])
        (Fuzz.oneOfValues
            [ InsertNote { atEnd = False }, InsertNote { atEnd = True }, Insert "a", Insert "b\nc", Split, Remove, Backspace, RemoveForward, Toggle "bold", ToggleBlock "bullet", SetLink (Just "https://x.test/"), InsertTable { rows = 1, columns = 2 }, pasted ]
        )


whole : Role -> List ( Range, Action ) -> List ( Range, Action ) -> Expect.Expectation
whole role before after =
    let
        start =
            List.foldl act (begin Editor "some words") before |> .screen |> .doc

        session =
            List.foldl act (begin role "some words") (before ++ after)

        settled verdict =
            Decide.decide "ed" verdict (always True) session.screen.doc |> Tuple.first |> view
    in
    [ view start, view session.screen.doc, settled Accepted, settled Rejected ]
        |> List.filter (String.contains "!")
        |> Expect.equal []


suite : Test
suite =
    describe "Notes"
        [ test "a note opens where the selection ends, with the caret inside" <|
            \_ -> run [ ( Range 0 1, InsertNote { atEnd = False } ), ( at 2, Insert "x" ) ] |> Expect.equal "a[x]b"
        , test "the caret stands between the marks" <|
            \_ -> (act ( at 1, InsertNote { atEnd = False } ) (begin Editor "ab")).screen.doc |> view |> Expect.equal "a[]b"
        , test "a selection that reaches into a note takes in all of it" <|
            \_ -> [ run (noted ++ [ ( Range 0 3, Remove ) ]), run (noted ++ [ ( Range 4 7, Remove ) ]), run (noted ++ [ ( Range 1 2, Remove ) ]) ] |> Expect.equal [ "b", "a", "ab" ]
        , test "a selection inside a note stays inside" <|
            \_ -> run (noted ++ [ ( Range 2 5, Insert "w" ) ]) |> Expect.equal "a[w]b"
        , test "a line break in a note parts its own paragraphs" <|
            \_ -> run (noted ++ [ ( at 3, Insert "1\n2" ), ( at 3, pasted ) ]) |> Expect.equal "a[xpn/q1/2yz]b"
        , test "Enter in a note stays in it" <|
            \_ -> run (noted ++ [ ( at 3, Split ) ]) |> Expect.equal "a[x/yz]b"
        , test "a note on a note follows it" <|
            \_ -> run (noted ++ [ ( at 3, InsertNote { atEnd = False } ) ]) |> Expect.equal "a[xyz][]b"
        , fuzz2 (Fuzz.constant []) (Fuzz.listOfLengthBetween 1 12 stepFuzzer) "no command of an editor cuts a note in two" (whole Editor)
        , fuzz2 (Fuzz.constant []) (Fuzz.listOfLengthBetween 1 12 stepFuzzer) "nor does a suggestion, whatever is decided" (whole Commenter)
        ]
