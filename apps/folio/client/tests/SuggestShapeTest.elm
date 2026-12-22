module SuggestShapeTest exposing (suite)

{-| Suggesting pictures and changes to tables. "you" may only suggest, and the
table was made by "me".
-}

import Access exposing (Role(..))
import Claims
import Decide exposing (Verdict(..))
import Dict
import Expect
import Fuzz exposing (Fuzzer)
import Grid
import Look exposing (Range)
import Proposed
import Rich exposing (Action(..), Command(..))
import Suggest
import Suggestions
import TablesTest exposing (pastedTable, sample, sketch)
import Tables
import Test exposing (Test, describe, fuzz, fuzz2, fuzzWith, test)
import Text exposing (Text)
import Undo


mine : String -> Bool
mine =
    String.startsWith "you-"


fit : Text -> Range -> Range
fit doc range =
    let
        size =
            (Text.drawing doc).size
    in
    Range (min size range.from) (min size range.to)


suggest : ( Range, Action ) -> Text -> Rich.Edit
suggest ( range, action ) doc =
    Suggest.perform { site = "you", mine = mine, now = 5 } Dict.empty (fit doc range) action doc


edit : ( Range, Action ) -> Text -> Rich.Edit
edit ( range, action ) doc =
    Tables.perform "ed" Dict.empty (fit doc range) action doc


settle : Verdict -> Text -> Text
settle verdict =
    Decide.decide "ed" verdict (always True) >> Tuple.first


at : Int -> Range
at position =
    Range position position


picture : String
picture =
    String.repeat 64 "a" ++ "-10x20"


pasted : Rich.Pasted
pasted =
    { runs = [ { text = "￼", attributes = Dict.singleton "image" picture } ], ending = Dict.empty }


commands : List Action
commands =
    List.map Table [ RowAbove, RowBelow, ColumnLeft, ColumnRight, DeleteRows, DeleteColumns, DeleteTable, HeaderRow, NextRow ]
        ++ [ InsertTable { rows = 2, columns = 2 } ]


writing : List Action
writing =
    [ Insert "x", Insert "y\nz", Split, Remove, Backspace, Toggle "bold", ToggleBlock "bullet", Paste pasted, Paste (pastedTable [ [ "p", "q" ], [ "r", "s" ] ]), SetPicture { alt = Just "a cat", width = Just "40" } ]


step : List Action -> Fuzzer ( Range, Action )
step actions =
    Fuzz.map3 (\from count action -> ( Range from (from + count), action ))
        (Fuzz.intRange 0 18)
        (Fuzz.oneOf [ Fuzz.constant 0, Fuzz.intRange 0 12 ])
        (Fuzz.oneOfValues actions)


summaries : Text -> List (List ( String, String ))
summaries doc =
    Suggestions.list (Claims.annotate doc) doc |> List.map Suggestions.summary


said : String -> ( Range, Action ) -> List ( String, String ) -> Test
said name each expected =
    test name <| \_ -> suggest each sample |> .doc |> summaries |> Expect.equal [ expected ]


inAll : Text -> List String
inAll doc =
    List.map sketch [ settle Accepted doc, settle Rejected doc ]


suite : Test
suite =
    describe "Suggesting pictures and tables"
        [ fuzzWith { runs = 600, distribution = Test.noDistribution } (step commands) "accepting a suggested change to a table is the same as making it" <|
            \each ->
                let
                    proposed =
                        (suggest each sample).doc
                in
                Expect.equal [ sketch (edit each sample).doc, sketch sample ] (inAll proposed)
        , fuzzWith { runs = 800, distribution = Test.noDistribution } (Fuzz.listOfLengthBetween 1 8 (Fuzz.oneOf [ step commands, step writing ])) "nothing of it is refused, rejecting all of it leaves no trace, and neither does undoing it" <|
            \steps ->
                let
                    go each ( doc, undo, problem ) =
                        let
                            done =
                                suggest each doc
                        in
                        ( done.doc
                        , Undo.record 0 done.operations undo
                        , if problem == Nothing && not (Proposed.lawful Commenter mine done.doc done.operations) then
                            Just (Debug.toString each)

                          else
                            problem
                        )

                    ( after, history, refused ) =
                        List.foldl go ( sample, Undo.empty, Nothing ) steps

                    back ( doc, undo, problem ) =
                        case Undo.undoAs { site = "you", strictly = True, mine = mine } undo doc of
                            Just reversal ->
                                back
                                    ( reversal.doc
                                    , reversal.undo
                                    , if Proposed.lawful Commenter mine reversal.doc reversal.operations then
                                        problem

                                      else
                                        Just "undo"
                                    )

                            Nothing ->
                                ( doc, undo, problem )

                    ( undone, _, refusedLater ) =
                        back ( after, history, refused )
                in
                Expect.equal
                    { refused = Nothing, rejected = sketch sample, withdrawn = sketch sample, undone = sketch sample, left = [] }
                    { refused = refusedLater, rejected = sketch (settle Rejected after), withdrawn = sketch (settle Withdrawn after), undone = sketch undone, left = summaries undone }
        , fuzz2 (Fuzz.listOfLengthBetween 1 5 (step commands)) (Fuzz.oneOfValues [ Accepted, Rejected ]) "a decision can be undone" <|
            \steps verdict ->
                let
                    before =
                        List.foldl (\each doc -> (suggest each doc).doc) sample steps

                    ( decided, operations ) =
                        Decide.decide "ed" verdict (always True) before
                in
                Undo.undo "ed" (Undo.record 0 operations Undo.empty) decided
                    |> Maybe.map (.doc >> (\doc -> ( sketch doc, List.length (Grid.removed doc) )))
                    |> Maybe.withDefault ( sketch decided, 0 )
                    |> Expect.equal ( sketch before, 0 )
        , fuzz (step commands) "words that somebody writes meanwhile are all still there" <|
            \each ->
                let
                    proposed =
                        (suggest each sample).doc

                    size =
                        (Text.drawing proposed).size

                    written =
                        List.foldl (\position doc -> (edit ( at position, Insert "w" ) doc).doc) proposed (List.reverse (List.range 0 size))

                    count doc =
                        String.filter ((==) 'w') (sketch doc) |> String.length
                in
                Expect.equal [ size + 1, size + 1 ] (List.map count [ settle Accepted written, settle Rejected written ])
        , test "a row that somebody else wrote in stays when it was only proposed" <|
            \_ ->
                (suggest ( at 4, Table RowBelow ) sample).doc |> edit ( at 8, Insert "w" ) |> .doc |> settle Rejected |> sketch |> Expect.equal "top;#a|b/w|/c|d;end"
        , test "a column added meanwhile goes along with the row" <|
            \_ ->
                (suggest ( at 8, Table DeleteRows ) sample).doc |> edit ( at 4, Table ColumnRight ) |> .doc |> settle Accepted |> sketch |> Expect.equal "top;#a||b;end"
        , test "a picture is a proposal like any text, and so is how it looks" <|
            \_ ->
                let
                    withPicture =
                        (suggest ( at 1, Paste pasted ) sample).doc

                    accepted =
                        settle Accepted withPicture

                    described =
                        (suggest ( Range 1 2, SetPicture { alt = Just "a cat", width = Just "40" } ) accepted).doc

                    look doc =
                        (Look.look (Range 1 2) (Text.drawing doc)).inline |> Dict.filter (\name _ -> Claims.kindOf name == Nothing) |> Dict.toList
                in
                Expect.equal
                    ( [ sketch withPicture, sketch (settle Rejected withPicture) ]
                    , [ look accepted, look described, look (settle Accepted described) ]
                    , summaries withPicture ++ summaries described
                    )
                    ( [ "t￼op;#a|b/c|d;end", "top;#a|b/c|d;end" ]
                    , [ [ ( "image", picture ) ], [ ( "image", picture ) ], [ ( "alt", "a cat" ), ( "image", picture ), ( "width", "40" ) ] ]
                    , [ [ ( "Add", "[picture]" ) ], [ ( "Format", "described as “a cat”, 40 pixels wide" ) ] ]
                    )
        , test "a proposal cannot turn text into a picture or move a cell" <|
            \_ ->
                Claims.changeOf """{"at":1,"set":{"image":"x","cell":"t/r/c","gone":"all","width":"40","head":"no"}}"""
                    |> Expect.equal (Dict.singleton "width" (Just "40"))
        , said "a new row" ( at 4, Table RowBelow ) [ ( "Add", "a table row" ) ]
        , said "a new column" ( at 4, Table ColumnRight ) [ ( "Add", "a table column" ) ]
        , said "a new table" ( at 0, InsertTable { rows = 2, columns = 3 } ) [ ( "Add", "a table, 2 by 3" ) ]
        , said "a row less" ( at 8, Table DeleteRows ) [ ( "Delete", "a table row" ), ( "including", "cd" ) ]
        , said "a table less" ( at 8, Table DeleteTable ) [ ( "Delete", "a table" ), ( "including", "abcd" ) ]
        , said "no header" ( at 8, Table HeaderRow ) [ ( "Format", "no header row" ) ]
        ]
