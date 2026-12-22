module SuggestTest exposing (suite)

{-| Suggesting, deciding and going back. "me" may only suggest, and "ed" may
edit. Proposals are written in brackets below: `+new+` and `-old-`.
-}

import Access exposing (Role(..))
import Claims exposing (Kind(..))
import Decide exposing (Verdict(..))
import Dict
import Expect exposing (Expectation)
import Fuzz exposing (Fuzzer)
import Look exposing (Range)
import Operation exposing (Operation)
import Proposed
import Restore
import Rich exposing (Action(..))
import Set
import Suggest
import Test exposing (Test, describe, fuzz2, fuzzWith, test)
import Text exposing (Text)
import Undo exposing (Undo)


mine : String -> Bool
mine =
    String.startsWith "me-"


write : String -> Text
write text =
    Tuple.first (Text.edit "seed" text Text.empty)


suggest : Range -> Action -> Text -> Text
suggest range action doc =
    (Suggest.perform { site = "me", mine = mine, now = 1 } Dict.empty range action doc).doc


by : String -> Range -> Action -> Text -> Text
by site range action doc =
    (Suggest.perform { site = site, mine = String.startsWith (site ++ "-"), now = 1 } Dict.empty range action doc).doc


settle : Verdict -> (String -> Bool) -> Text -> Text
settle verdict chosen doc =
    Decide.decide "ed" verdict chosen doc |> Tuple.first


all : String -> Bool
all _ =
    True


names : Text -> List String
names doc =
    (Claims.annotate doc).pieces
        |> List.concatMap (.attributes >> Dict.keys)
        |> List.filterMap Claims.kindOf
        |> List.map Tuple.second
        |> Set.fromList
        |> Set.toList


{-| The text with proposals marked.
-}
view : Text -> String
view doc =
    let
        has kind piece =
            Dict.keys piece.attributes |> List.filterMap Claims.kindOf |> List.any (Tuple.first >> (==) kind)

        wrap kind sign piece text =
            if has kind piece then
                sign ++ text ++ sign

            else
                text
    in
    (Claims.annotate doc).pieces
        |> List.map (\piece -> piece.text |> wrap Insertion "+" piece |> wrap Removal "-" piece |> wrap Formatting "*" piece)
        |> String.concat
        |> String.replace "++" ""
        |> String.replace "--" ""


{-| One character at a time, with everything that shows.
-}
summary : Text.Drawing -> ( List ( Char, List ( String, String ) ), List ( String, String ) )
summary drawing =
    let
        shows char name =
            Claims.kindOf name /= Nothing || (char == '\n') == List.member name [ "block", "align", "indent" ]

        -- An undone proposal may come back under another name.
        plain =
            Dict.toList >> List.map (\( name, value ) -> ( Claims.kindOf name |> Maybe.map (Tuple.first >> (\kind -> Claims.markName kind "")) |> Maybe.withDefault name, value ))
    in
    ( List.concatMap (\piece -> String.toList piece.text |> List.map (\char -> ( char, plain (Dict.filter (\name _ -> shows char name) piece.attributes) ))) drawing.pieces
    , plain (Dict.filter (\name _ -> shows '\n' name) drawing.ending)
    )


{-| What has been accepted: all but the proposals.
-}
accepted : Text -> ( List ( Char, List ( String, String ) ), List ( String, String ) )
accepted doc =
    let
        parts =
            Claims.shown (Claims.read (Text.marks doc)) (Text.drawing doc)

        isProposed part =
            Dict.keys part.proposals |> List.filterMap Claims.kindOf |> List.any (Tuple.first >> (==) Insertion)

        settled attributes =
            Dict.filter (\name _ -> Claims.kindOf name == Nothing) attributes
    in
    summary
        { pieces = List.filter (not << isProposed) parts |> List.map (\part -> { start = part.start, text = part.text, size = part.size, attributes = part.attributes })
        , ending = settled (Text.drawing doc).ending
        , size = 0
        }


type Step
    = Suggested Range Action
    | Edited Range Action
    | Decided Verdict Int
    | Back
    | Forth
    | EditorBack


type alias World =
    { doc : Text, undo : Undo, editor : Undo, broken : Maybe String }


actions : List Action
actions =
    [ Insert "a", Insert "bc", Insert "x\ny", Split, Remove, Backspace, RemoveForward, Paste { runs = [ { text = "￼", attributes = Dict.singleton "note" "n/open" }, { text = "w", attributes = Dict.empty }, { text = "￼", attributes = Dict.singleton "note" "n/close" } ], ending = Dict.empty }, Toggle "bold", Set "color" (Just "red"), ToggleBlock "bullet", SetBlock "block" (Just "h1"), Indent 1, SetLink (Just "https://x.test/"), Paste { runs = [ { text = "p", attributes = Dict.singleton "italic" "on" }, { text = "\n", attributes = Dict.singleton "block" "h2" }, { text = "q", attributes = Dict.empty } ], ending = Dict.empty } ]


range_ : Fuzzer Range
range_ =
    Fuzz.map2 (\from count -> Range from (from + count)) (Fuzz.intRange 0 14) (Fuzz.oneOf [ Fuzz.constant 0, Fuzz.intRange 0 5 ])


action_ : Fuzzer Action
action_ =
    Fuzz.oneOfValues actions


stepFuzzer : Fuzzer Step
stepFuzzer =
    Fuzz.frequency
        [ ( 6, Fuzz.map2 Suggested range_ action_ )
        , ( 2, Fuzz.map2 Edited range_ action_ )
        , ( 2, Fuzz.map2 Decided (Fuzz.oneOfValues [ Accepted, Rejected ]) (Fuzz.intRange 0 4) )
        , ( 2, Fuzz.constant Back )
        , ( 1, Fuzz.constant Forth )
        , ( 1, Fuzz.constant EditorBack )
        ]


fit : Text -> Range -> Range
fit doc range =
    let
        size =
            (Text.drawing doc).size
    in
    Range (min size range.from) (min size range.to)


act : Step -> World -> World
act step world =
    let
        strict =
            { site = "me", strictly = True, mine = mine }

        suggested what operations doc undo =
            { world
                | doc = doc
                , undo = undo
                , broken =
                    if world.broken /= Nothing then
                        world.broken

                    else if not (Proposed.lawful Commenter mine doc operations) then
                        Just (what ++ " would be refused: " ++ Debug.toString operations)

                    else if accepted doc /= accepted world.doc then
                        Just (what ++ " changed accepted text, from " ++ view world.doc ++ " to " ++ view doc)

                    else
                        Nothing
            }

        travel what move =
            case move of
                Just back ->
                    suggested what back.operations back.doc back.undo

                Nothing ->
                    world
    in
    case step of
        Suggested range action ->
            let
                edit =
                    Suggest.perform { site = "me", mine = mine, now = 1 } Dict.empty (fit world.doc range) action world.doc
            in
            suggested (Debug.toString action) edit.operations edit.doc (Undo.record 0 edit.operations world.undo)

        Edited range action ->
            let
                edit =
                    Rich.perform "ed" Dict.empty (fit world.doc range) action world.doc
            in
            { world | doc = edit.doc, editor = Undo.record 0 edit.operations world.editor }

        Decided verdict number ->
            let
                chosen =
                    List.drop number (names world.doc) |> List.head

                ( doc, operations ) =
                    Decide.decide "ed" verdict (\name -> number == 4 || Just name == chosen) world.doc
            in
            { world | doc = doc, editor = Undo.record 0 operations world.editor }

        Back ->
            travel "Undo" (Undo.undoAs strict world.undo world.doc)

        Forth ->
            travel "Redo" (Undo.redoAs strict world.undo world.doc)

        EditorBack ->
            case Undo.undo "ed" world.editor world.doc of
                Just back ->
                    { world | doc = back.doc, editor = back.undo }

                Nothing ->
                    world


begin : World
begin =
    { doc = write "one two\nthree", undo = Undo.empty, editor = Undo.empty, broken = Nothing }


exhaust : (Undo -> Text -> Maybe Undo.Reversal) -> ( Text, Undo ) -> ( Text, Undo )
exhaust move ( doc, undo ) =
    case move undo doc of
        Just back ->
            exhaust move ( back.doc, back.undo )

        Nothing ->
            ( doc, undo )


suite : Test
suite =
    describe "Suggesting"
        [ test "typing over a word is one suggestion that replaces it" <|
            \_ ->
                let
                    doc =
                        write "a cat sat" |> suggest (Range 2 5) (Insert "d") |> suggest (Range 6 6) (Insert "og")
                in
                Expect.equal
                    [ "a -cat-+dog+ sat", "a dog sat", "a cat sat", "1" ]
                    [ view doc, view (settle Accepted all doc), view (settle Rejected all doc), String.fromInt (List.length (names doc)) ]
        , test "Backspace leaves the caret before the letter, and Delete after it" <|
            \_ ->
                [ Backspace, RemoveForward ]
                    |> List.map (\action -> (Suggest.perform { site = "me", mine = mine, now = 1 } Dict.empty (Range 1 2) action (write "abc")).selection)
                    |> Expect.equal [ Just (Range 1 1), Just (Range 2 2) ]
        , test "deleting one's own proposal really deletes it, and only it" <|
            \_ ->
                write "ab" |> suggest (Range 1 1) (Insert "xy") |> suggest (Range 0 2) Remove |> view |> Expect.equal "-a-+y+b"
        , test "two people may propose to remove the same words" <|
            \_ ->
                let
                    doc =
                        write "one two" |> by "me" (Range 0 5) Remove |> by "you" (Range 2 7) Remove

                    only site =
                        String.startsWith (site ++ "-")
                in
                [ doc, settle Accepted (only "me") doc, settle Rejected (only "me") doc, settle Accepted (only "you") (settle Rejected (only "me") doc) ]
                    |> List.map view
                    |> Expect.equal [ "-one two-", "-wo-", "on-e two-", "on" ]
        , test "what an editor types inside a proposal is ordinary text" <|
            \_ ->
                let
                    doc =
                        write "ab" |> suggest (Range 1 1) (Insert "xyz") |> (\it -> (Rich.perform "ed" Dict.empty (Range 2 2) (Insert "!") it).doc)
                in
                [ doc, settle Rejected all doc, settle Accepted all doc ] |> List.map view |> Expect.equal [ "a+x+!+yz+b", "a!b", "ax!yzb" ]
        , test "a proposed paragraph break looks like one, and goes without a trace" <|
            \_ ->
                let
                    list =
                        (Rich.perform "ed" Dict.empty (Range 0 0) (SetBlock "block" (Just "bullet")) (write "onetwo")).doc

                    doc =
                        suggest (Range 3 3) Split list

                    blocks =
                        Claims.annotate >> Look.paragraphs >> List.map (.attributes >> Dict.get "block")
                in
                Expect.equal
                    ( ( view doc, blocks doc ), summary (Text.drawing list) )
                    ( ( "one+\n+two", [ Just "bullet", Just "bullet" ] ), summary (Text.drawing (settle Rejected all doc)) )
        , test "a proposed look shows, but is not the look of the text" <|
            \_ ->
                let
                    doc =
                        write "one two" |> suggest (Range 0 3) (Toggle "bold")

                    bold drawing =
                        List.filter (.attributes >> Dict.member "bold") drawing.pieces |> List.map .text
                in
                Expect.equal
                    ( ( [ "one" ], [] ), ( [ "one" ], "*one* two" ), "one two" )
                    ( ( bold (Claims.annotate doc), bold (Text.drawing doc) ), ( bold (Text.drawing (settle Accepted all doc)), view doc ), view (suggest (Range 0 3) (Toggle "bold") doc) )
        , test "words added while someone accepts are still only proposed" <|
            \_ ->
                let
                    seen =
                        write "ab" |> suggest (Range 1 1) (Insert "xz")

                    -- The editor's clock is far ahead, so that mark is newer.
                    ( _, deciding ) =
                        List.foldl (\_ doc -> Tuple.first (Text.put "ed" "title" (Just "t") doc)) seen (List.range 1 9) |> Decide.decide "ed" Accepted all

                    puts =
                        List.foldl (\_ ( doc, done ) -> Text.put "ed" "title" (Just "t") doc |> Tuple.mapSecond (\more -> done ++ more)) ( seen, [] ) (List.range 1 9) |> Tuple.second

                    late =
                        suggest (Range 2 2) (Insert "y") seen
                in
                view (Text.apply (puts ++ deciding) late) |> Expect.equal "ax+y+zb"
        , test "hostile proposals of a look are reduced to what the editor knows" <|
            \_ ->
                Claims.changeOf """{"at":1,"set":{"link":"javascript:alert(1)","onclick":"x","bold":"on","align":null,"style":null}}"""
                    |> Expect.equal (Dict.fromList [ ( "bold", Just "on" ), ( "align", Nothing ) ])
        , fuzzWith { runs = 1500, distribution = Test.noDistribution } (Fuzz.listOfLengthBetween 1 14 stepFuzzer) "nothing someone who only suggests can do is refused or touches accepted text" <|
            \steps ->
                case (List.foldl act begin steps).broken of
                    Just problem ->
                        Expect.fail problem

                    Nothing ->
                        Expect.pass
        , fuzz2 (Fuzz.listOfLengthBetween 0 6 stepFuzzer) (Fuzz.listOfLengthBetween 1 6 (Fuzz.map2 Suggested range_ action_)) "undoing suggestions leaves no trace, and redoing brings them back" <|
            \before steps ->
                let
                    start =
                        List.foldl act begin before |> .doc

                    after =
                        List.foldl act { begin | doc = start } steps

                    strict =
                        { site = "me", strictly = True, mine = mine }

                    ( undone, future ) =
                        exhaust (Undo.undoAs strict) ( after.doc, after.undo )

                    ( redone, _ ) =
                        exhaust (Undo.redoAs strict) ( undone, future )

                    look =
                        Claims.annotate >> summary
                in
                Expect.equal ( look start, look after.doc ) ( look undone, look redone )
        , fuzz2 (Fuzz.listOfLengthBetween 1 10 stepFuzzer) (Fuzz.oneOfValues [ Accepted, Rejected ]) "undoing a decision makes suggestions of the text again, and settles nothing else" <|
            \steps verdict ->
                let
                    before =
                        (List.foldl act begin steps).doc

                    ( decided, operations ) =
                        Decide.decide "ed" verdict all before

                    look =
                        Claims.annotate >> summary

                    undone =
                        Undo.undo "ed" (Undo.record 0 operations Undo.empty) decided |> Maybe.map .doc |> Maybe.withDefault decided
                in
                Expect.all
                    [ \_ -> look undone |> Expect.equal (look before)
                    , \_ -> names decided |> Expect.equal []
                    , \_ ->
                        if verdict == Rejected then
                            summary (Claims.annotate decided) |> Expect.equal (accepted before)

                        else
                            Expect.pass
                    ]
                    ()
        , fuzz2 (Fuzz.listOfLengthBetween 0 6 stepFuzzer) (Fuzz.listOfLengthBetween 1 6 stepFuzzer) "restoring brings back the accepted text and leaves every open suggestion" <|
            \early late ->
                let
                    then_ =
                        List.foldl act begin early |> .doc

                    now =
                        List.foldl act { begin | doc = then_ } late |> .doc

                    drawn =
                        Claims.annotate then_

                    -- As the server sends it, with proposals named but no look of theirs applied.
                    revision =
                        { runs =
                            Claims.shown (Claims.read (Text.marks then_)) (Text.drawing then_)
                                |> List.map (\part -> { text = part.text, attributes = Dict.union part.proposals part.attributes })
                        , ending = drawn.ending |> Dict.filter (\name _ -> Claims.kindOf name /= Nothing) |> Dict.union (Text.drawing then_).ending
                        , gone = []
                        }

                    ( restored, _ ) =
                        Restore.restore "ed" revision now

                    added doc =
                        Claims.shown (Claims.read (Text.marks doc)) (Text.drawing doc)
                            |> List.filter (.proposals >> Dict.keys >> List.any (String.startsWith "suggest-insert:"))
                            |> List.map (\part -> ( part.start.counter, part.text ))
                            |> List.sort
                in
                Expect.equal ( accepted then_, added now ) ( accepted restored, added restored )
        , fuzz2 (Fuzz.listOfLengthBetween 0 6 stepFuzzer) (Fuzz.map2 Tuple.pair (Fuzz.listOfLengthBetween 1 4 (Fuzz.map2 Suggested range_ action_)) (Fuzz.oneOfValues [ Accepted, Rejected ])) "deciding and suggesting at once agree everywhere, and nothing unseen is accepted" <|
            \before ( steps, verdict ) ->
                let
                    start =
                        (List.foldl act begin before).doc

                    ( mineDoc, mineOps ) =
                        List.foldl
                            (\step ( doc, done ) ->
                                case step of
                                    Suggested range action ->
                                        Suggest.perform { site = "me", mine = mine, now = 1 } Dict.empty (fit doc range) action doc
                                            |> (\edit -> ( edit.doc, done ++ edit.operations ))

                                    _ ->
                                        ( doc, done )
                            )
                            ( start, [] )
                            steps

                    ( edDoc, edOps ) =
                        Decide.decide "ed" verdict all start

                    ( here, there ) =
                        ( Text.apply edOps mineDoc, Text.apply mineOps edDoc )

                    typed =
                        insertedBy mineOps

                    open =
                        Claims.shown (Claims.read (Text.marks here)) (Text.drawing here)
                            |> List.filter (\part -> Set.member ( part.start.counter, part.start.site ) typed)
                            |> List.filter (\part -> not (List.any (String.startsWith "suggest-insert:") (Dict.keys part.proposals)))
                in
                Expect.all
                    [ \_ -> Claims.annotate here |> .pieces |> List.map .text |> String.concat |> Expect.equal (Claims.annotate there |> .pieces |> List.map .text |> String.concat)
                    , \_ -> summary (Claims.annotate here) |> Expect.equal (summary (Claims.annotate there))
                    , \_ -> open |> Expect.equal []
                    ]
                    ()
        ]


insertedBy : List Operation -> Set.Set ( Int, String )
insertedBy operations =
    operations
        |> List.concatMap
            (\op ->
                case op.change of
                    Operation.Insert id _ text ->
                        List.indexedMap (\index _ -> ( id.counter + index, id.site )) (String.toList text)

                    _ ->
                        []
            )
        |> Set.fromList
