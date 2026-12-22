module RichTest exposing (suite)

import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Link
import Look exposing (Range)
import Operation exposing (Operation)
import Restore
import Rich exposing (Action(..))
import Test exposing (Test, describe, fuzz2, fuzz3, test)
import Text exposing (Text)
import Undo exposing (Undo)


{-| Paragraphs as ( style, text ), for comparing at a glance.
-}
shape : Text -> List ( String, String )
shape doc =
    let
        text =
            Text.toString doc

        drawing =
            Text.drawing doc
    in
    Look.paragraphs drawing
        |> List.map
            (\paragraph ->
                ( [ "block", "indent" ] |> List.filterMap (\name -> Dict.get name paragraph.attributes) |> String.join " "
                , String.slice paragraph.start paragraph.end text
                )
            )


run : List ( Range, Action ) -> Text -> Text
run actions doc =
    List.foldl (\( range, action ) current -> (Rich.perform "me" Dict.empty range action current).doc) doc actions


write : String -> Text
write text =
    Tuple.first (Text.edit "me" text Text.empty)


at : Int -> Range
at position =
    Range position position


looks : Text -> List ( String, List String )
looks doc =
    (Text.rendered doc).runs |> List.map (\each -> ( each.text, Dict.keys each.attributes ))


type alias Step =
    ( Range, Action )


stepFuzzer : Fuzzer Step
stepFuzzer =
    Fuzz.map3 (\from count action -> ( Range from (from + count), action ))
        (Fuzz.intRange 0 12)
        (Fuzz.intRange 0 4)
        (Fuzz.oneOfValues
            [ Insert "a", Insert "bc", Insert "\n", Paste { runs = [ { text = "￼", attributes = Dict.singleton "note" "n/open" }, { text = "￼", attributes = Dict.singleton "note" "n/close" } ], ending = Dict.empty }, Split, Remove, Backspace, Toggle "bold", Set "color" (Just "red"), ToggleBlock "bullet", SetBlock "block" (Just "h1"), Indent 1, SetLink (Just "https://x.test/") ]
        )


{-| Do a step with its positions brought inside the text, remembering it.
-}
act : String -> Step -> ( Text, Undo ) -> ( Text, Undo, List Operation )
act site ( range, action ) ( doc, undo ) =
    let
        size =
            (Text.drawing doc).size

        edit =
            Rich.perform site Dict.empty (Range (min size range.from) (min size range.to)) action doc
    in
    ( edit.doc, Undo.record 0 edit.operations undo, edit.operations )


suite : Test
suite =
    describe "Rich text"
        [ test "Enter at the end of a heading starts a plain paragraph" <|
            \_ ->
                write "Title"
                    |> run [ ( at 0, SetBlock "block" (Just "h1") ), ( at 5, Split ), ( at 6, Insert "x" ) ]
                    |> shape
                    |> Expect.equal [ ( "h1", "Title" ), ( "", "x" ) ]
        , test "Enter continues a list, and in an empty item leaves it" <|
            \_ ->
                let
                    two =
                        write "one" |> run [ ( at 0, SetBlock "block" (Just "bullet") ), ( at 3, Split ) ]
                in
                Expect.equal
                    ( [ ( "bullet", "one" ), ( "bullet", "" ) ], [ ( "bullet", "one" ), ( "", "" ) ] )
                    ( shape two, shape (run [ ( at 4, Split ) ] two) )
        , test "joining paragraphs keeps the first one's style" <|
            \_ ->
                write "Title\nbody"
                    |> run [ ( at 0, SetBlock "block" (Just "h1") ), ( Range 5 6, Backspace ) ]
                    |> shape
                    |> Expect.equal [ ( "h1", "Titlebody" ) ]
        , test "Backspace at the start of a list item outdents, then leaves the list, then joins" <|
            \_ ->
                let
                    back =
                        ( Range 1 2, Backspace )

                    list =
                        write "a\nb" |> run [ ( at 2, SetBlock "block" (Just "bullet") ), ( at 2, Indent 1 ) ]
                in
                List.map shape [ list, run [ back ] list, run [ back, back ] list, run [ back, back, back ] list ]
                    |> Expect.equal
                        [ [ ( "", "a" ), ( "bullet 1", "b" ) ]
                        , [ ( "", "a" ), ( "bullet", "b" ) ]
                        , [ ( "", "a" ), ( "", "b" ) ]
                        , [ ( "", "ab" ) ]
                        ]
        , test "typing over bold text stays bold" <|
            \_ ->
                write "a cat"
                    |> run [ ( Range 2 5, Toggle "bold" ), ( Range 2 5, Insert "dog" ) ]
                    |> looks
                    |> Expect.equal [ ( "a ", [] ), ( "dog", [ "bold" ] ) ]
        , test "pasted attributes are limited to what the editor knows" <|
            \_ ->
                write ""
                    |> run
                        [ ( at 0
                          , Paste
                                { runs =
                                    [ { text = "x"
                                      , attributes = Dict.fromList [ ( "link", "javascript:alert(1)" ), ( "onclick", "x" ), ( "bold", "on" ), ( "comment:t", "on" ) ]
                                      }
                                    ]
                                , ending = Dict.fromList [ ( "block", "h2" ), ( "align", "url(x)" ) ]
                                }
                          )
                        ]
                    |> (\doc -> ( looks doc, shape doc ))
                    |> Expect.equal ( [ ( "x", [ "bold" ] ) ], [ ( "h2", "x" ) ] )
        , test "only web and mail addresses become links" <|
            \_ ->
                [ "example.com/a", "HTTPS://example.com", "ada@example.com", "localhost:8080/x", "javascript:alert(1)", " JavaScript:alert(1)", "data:text/html,x", "java\tscript:x", "https://a b" ]
                    |> List.map Link.normalise
                    |> Expect.equal
                        [ Just "https://example.com/a", Just "HTTPS://example.com", Just "mailto:ada@example.com", Just "https://localhost:8080/x", Nothing, Nothing, Nothing, Nothing, Nothing ]
        , fuzz3 (Fuzz.listOfLengthBetween 0 8 stepFuzzer) (Fuzz.listOfLengthBetween 1 8 stepFuzzer) (Fuzz.constant ()) "undoing everything restores the look exactly, and redoing brings it back" <|
            \before steps _ ->
                let
                    ( start, _ ) =
                        List.foldl (\step ( doc, undo ) -> act "seed" step ( doc, undo ) |> (\( a, b, _ ) -> ( a, b ))) ( write "one\ntwo", Undo.empty ) before

                    ( after, history ) =
                        List.foldl (\step ( doc, undo ) -> act "me" step ( doc, undo ) |> (\( a, b, _ ) -> ( a, b ))) ( start, Undo.empty ) steps

                    ( undone, future ) =
                        exhaust Undo.undo ( after, history )

                    ( redone, _ ) =
                        exhaust Undo.redo ( undone, future )
                in
                Expect.equal ( summary start, summary after ) ( summary undone, summary redone )
        , fuzz2 (Fuzz.listOfLengthBetween 1 8 stepFuzzer) (Fuzz.listOfLengthBetween 1 8 stepFuzzer) "undo leaves what someone else typed" <|
            \mine theirs ->
                let
                    seed =
                        write "one\ntwo"

                    ( myDoc, history ) =
                        List.foldl (\step state -> act "me" step state |> (\( a, b, _ ) -> ( a, b ))) ( seed, Undo.empty ) mine

                    ( _, theirOps ) =
                        List.foldl (\step ( doc, ops ) -> act "you" step ( doc, Undo.empty ) |> (\( a, _, new ) -> ( a, ops ++ new ))) ( seed, [] ) theirs

                    ( undone, _ ) =
                        exhaust Undo.undo ( Text.apply theirOps myDoc, history )

                    typedBy doc =
                        (Text.drawing doc).pieces |> List.filter (\piece -> piece.start.site == "you") |> List.map .text |> String.concat
                in
                Expect.equal (typedBy (Text.apply theirOps seed)) (typedBy undone)
        , fuzz2 (Fuzz.listOfLengthBetween 0 10 stepFuzzer) (Fuzz.listOfLengthBetween 0 10 stepFuzzer) "restoring reaches exactly the earlier revision" <|
            \early late ->
                let
                    go steps doc =
                        List.foldl (\step ( current, undo ) -> act "me" step ( current, undo ) |> (\( a, b, _ ) -> ( a, b ))) ( doc, Undo.empty ) steps |> Tuple.first

                    target =
                        go early (write "one two\nthree")

                    { runs, ending } =
                        Text.rendered target

                    revision =
                        { runs = List.map (\each -> { text = each.text, attributes = each.attributes }) runs, ending = ending, gone = [] }
                in
                Restore.restore "you" revision (go late target)
                    |> Tuple.first
                    |> summary
                    |> Expect.equal (summary target)
        , test "restoring leaves comments elsewhere alone" <|
            \_ ->
                let
                    old =
                        write "first line\nsecond line"

                    commented =
                        Text.format "me" { position = 11, count = 6, name = "comment:t", value = Just "on", grows = False } old |> Tuple.first

                    changed =
                        run [ ( Range 0 5, Insert "1st" ) ] commented
                in
                Restore.restore "me" { runs = [ { text = "first line\nsecond line", attributes = Dict.empty } ], ending = Dict.empty, gone = [] } changed
                    |> Tuple.first
                    |> looks
                    |> Expect.equal [ ( "first line\n", [] ), ( "second", [ "comment:t" ] ), ( " line", [] ) ]
        ]


exhaust : (String -> Undo -> Text -> Maybe Undo.Reversal) -> ( Text, Undo ) -> ( Text, Undo )
exhaust step ( doc, history ) =
    case step "me" history doc of
        Just back ->
            exhaust step ( back.doc, back.undo )

        Nothing ->
            ( doc, history )


{-| Everything visible, one character at a time, ignoring who typed it. An
attribute counts only where it shows.
-}
summary : Text -> ( List ( Char, List ( String, String ) ), List ( String, String ) )
summary doc =
    let
        drawing =
            Text.drawing doc

        shows char name =
            (char == '\n') == List.member name [ "block", "align", "indent" ]
    in
    ( List.concatMap (\piece -> String.toList piece.text |> List.map (\char -> ( char, Dict.toList (Dict.filter (\name _ -> shows char name) piece.attributes) ))) drawing.pieces
    , Dict.toList (Dict.filter (\name _ -> shows '\n' name) drawing.ending)
    )
