module TablesTest exposing (pastedTable, sample, sketch, suite)

import Dict exposing (Dict)
import Expect
import Fuzz exposing (Fuzzer)
import Grid
import Look exposing (Range)
import Names
import Operation exposing (Operation)
import Restore
import Rich exposing (Action(..), Command(..))
import Set
import Tables
import Test exposing (Test, describe, fuzz, fuzz3, test)
import Text exposing (Text)
import Undo


{-| Tables as "#a|b/c+d|", with a # before a header row, and lines apart.
-}
sketch : Text -> String
sketch doc =
    let
        text =
            Text.toString doc

        words { paragraph } =
            String.slice paragraph.start paragraph.end text

        table grid =
            (if grid.header then
                "#"

             else
                ""
            )
                ++ String.join "/"
                    (List.map
                        (\row ->
                            String.join "|"
                                (List.map
                                    (\column -> List.filter (\cell -> cell.row == row && cell.column == column) grid.cells |> List.map words |> String.join "+")
                                    grid.columns
                                )
                        )
                        grid.rows
                    )

        lines =
            Look.paragraphs (Text.drawing doc)
                |> List.filter (\each -> not (Dict.member "cell" each.attributes))
                |> List.map (\each -> ( each.start, String.slice each.start each.end text ))
    in
    (lines ++ List.map (\grid -> ( grid.start, table grid )) (List.filter (.rows >> List.isEmpty >> not) (Grid.grids doc)))
        |> List.sortBy Tuple.first
        |> List.map Tuple.second
        |> String.join ";"


do : List ( Range, Action ) -> Text -> Text
do actions doc =
    List.foldl (\( range, action ) current -> (perform "me" range action current).doc) doc actions


perform : String -> Range -> Action -> Text -> Rich.Edit
perform site =
    Tables.perform site Dict.empty


at : Int -> Range
at position =
    Range position position


{-| "top", then a table of a b / c d with a header, then "end".
-}
sample : Text
sample =
    Tuple.first (Text.edit "me" "top\nend" Text.empty)
        |> do [ ( at 0, InsertTable { rows = 2, columns = 2 } ), ( at 4, Insert "a" ), ( at 6, Insert "b" ), ( at 8, Insert "c" ), ( at 10, Insert "d" ) ]


after : String -> List ( Range, Action ) -> String -> Test
after name actions expected =
    test name <| \_ -> do actions sample |> sketch |> Expect.equal expected


pastedTable : List (List String) -> Rich.Pasted
pastedTable rows =
    { runs =
        List.indexedMap
            (\row cells ->
                List.indexedMap
                    (\column words ->
                        [ { text = words, attributes = Dict.empty }, { text = "\n", attributes = Dict.singleton "cell" ("p/r" ++ String.fromInt row ++ "/c" ++ String.fromInt column) } ]
                    )
                    cells
                    |> List.concat
            )
            rows
            |> List.concat
    , ending = Dict.empty
    }


{-| Lines that say which cell of a table they are in, as other people's edits may
leave them. The last line says nothing.
-}
marked : List ( String, String ) -> Text
marked lines =
    let
        mark ( words, cell ) ( doc, at_ ) =
            let
                end =
                    at_ + String.length words
            in
            ( if cell == "" then
                doc

              else
                Text.format "me" { position = end, count = 1, name = "cell", value = Just cell, grows = False } doc |> Tuple.first
            , end + 1
            )

        blank =
            Tuple.first (Text.edit "me" (String.concat (List.map (Tuple.first >> (\words -> words ++ "\n")) lines)) Text.empty)
    in
    List.foldl mark ( blank, 0 ) lines |> Tuple.first


suite : Test
suite =
    describe "Tables"
        [ describe "Shape"
            [ after "a new table" [] "top;#a|b/c|d;end"
            , after "a row below" [ ( at 4, Table RowBelow ) ] "top;#a|b/|/c|d;end"
            , after "a row below the last" [ ( at 10, Table RowBelow ) ] "top;#a|b/c|d/|;end"
            , after "a row above the header is the header" [ ( at 4, Table RowAbove ), ( at 4, Insert "x" ) ] "top;#x|/a|b/c|d;end"
            , after "a column between" [ ( at 4, Table ColumnRight ), ( at 6, Insert "x" ) ] "top;#a|x|b/c||d;end"
            , after "a column on each side" [ ( at 4, Table ColumnLeft ), ( at 12, Table ColumnRight ) ] "top;#|a|b|/|c|d|;end"
            , after "less a row" [ ( at 4, Table DeleteRows ) ] "top;c|d;end"
            , after "less a column" [ ( at 6, Table DeleteColumns ) ] "top;#a/c;end"
            , after "less every row" [ ( Range 4 10, Table DeleteRows ) ] "top;end"
            , after "less the table" [ ( at 4, Table DeleteTable ) ] "top;end"
            , after "without a header" [ ( at 8, Table HeaderRow ) ] "top;a|b/c|d;end"
            , after "with one again" [ ( at 8, Table HeaderRow ), ( at 8, Table HeaderRow ) ] "top;#a|b/c|d;end"
            , test "many columns in one place" <|
                \_ ->
                    List.foldl (\_ -> do [ ( at 5, Table ColumnRight ) ]) sample (List.range 1 60)
                        |> Grid.at 4
                        |> Maybe.map (.columns >> List.length)
                        |> Expect.equal (Just 50)
            , test "names between names" <|
                \_ ->
                    [ ( "", Just "i-x" ), ( "i-a", Just "i-b" ), ( "z-a", Nothing ), ( "", Just "0" ), ( "i", Just "i-0" ), ( "a-1", Just "a-10" ) ]
                        |> List.map (\( low, high ) -> Names.between "u" low high |> Maybe.map (\found -> low < found && Maybe.withDefault True (Maybe.map ((<) found) high)))
                        |> Expect.equal (List.repeat 6 (Just True))
            ]
        , describe "Writing and deleting"
            [ after "Enter stays in the cell" [ ( at 5, Split ), ( at 6, Insert "x" ) ] "top;#a+x|b/c|d;end"
            , after "Backspace at the start of a cell" [ ( Range 5 6, Backspace ) ] "top;#a|b/c|d;end"
            , after "Backspace after the table" [ ( Range 11 12, Backspace ) ] "top;#a|b/c|d;end"
            , after "Delete before the table" [ ( Range 3 4, Remove ) ] "top;#a|b/c|d;end"
            , after "an empty line before goes" [ ( Range 0 3, Remove ), ( Range 0 1, Backspace ) ] "#a|b/c|d;end"
            , after "a block of cells" [ ( Range 6 11, Remove ) ] "top;#a|/c|;end"
            , after "typing over a block" [ ( Range 4 8, Insert "x" ) ] "top;#x|b/|d;end"
            , after "from outside into a cell" [ ( Range 1 7, Remove ) ] "t;#|/c|d;end"
            , after "from a cell to outside" [ ( Range 8 13, Remove ) ] "top;#a|b/|;nd"
            , after "over the whole table" [ ( Range 1 13, Remove ) ] "tnd"
            , after "everything" [ ( Range 0 15, Remove ) ] ""
            , after "Enter above the table" [ ( Range 0 4, Remove ), ( at 0, Split ) ] ";#a|b/c|d;end"
            , test "formatting a block leaves the others" <|
                \_ ->
                    do [ ( Range 6 11, Toggle "bold" ), ( Range 6 11, SetBlock "align" (Just "right") ) ] sample
                        |> Text.drawing
                        |> .pieces
                        |> List.filter (\piece -> Dict.member "bold" piece.attributes)
                        |> List.map .text
                        |> Expect.equal [ "b", "d" ]
            ]
        , describe "Pasting"
            [ after "a table into a line" [ ( at 2, Paste (pastedTable [ [ "x", "y" ] ]) ) ] "to;x|y;p;#a|b/c|d;end"
            , after "a table over cells" [ ( at 10, Paste (pastedTable [ [ "w", "x" ], [ "y", "z" ] ]) ) ] "top;#a|b|/c|w|x/|y|z;end"
            , after "lines into a cell" [ ( at 5, Paste { runs = [ { text = "x", attributes = Dict.empty }, { text = "\n", attributes = Dict.singleton "block" "h1" }, { text = "y", attributes = Dict.empty } ], ending = Dict.empty } ) ] "top;#ax+y|b/c|d;end"
            , test "twice gives two tables" <|
                \_ ->
                    do [ ( at 3, Paste (pastedTable [ [ "x" ] ]) ) ] sample
                        |> do [ ( at 3, Paste (pastedTable [ [ "x" ] ]) ) ]
                        |> Grid.grids
                        |> List.map .table
                        |> Set.fromList
                        |> Set.size
                        |> Expect.equal 3
            ]
        , describe "Tables that are cut up"
            [ test "pasting over a cell in two places leaves what is between them" <|
                \_ ->
                    marked [ ( "a", "t/r/c1" ), ( "b", "t/r/c2" ), ( "c", "t/r/c1" ) ]
                        |> do [ ( at 0, Paste (pastedTable [ [ "x" ] ]) ) ]
                        |> sketch
                        |> Expect.equal "x|b;"
            , test "pasting into the second part of a table leaves the first" <|
                \_ ->
                    cutTable
                        |> do [ ( at 8, Paste (pastedTable [ [ "x", "y" ] ]) ) ]
                        |> sketch
                        |> Expect.equal "a|b;mid;x|y/|d;"
            , test "a cell nobody has made is made in the part it was drawn in" <|
                \_ ->
                    do [ ( at 8, FillCell "t/r/c2" ), ( at 10, Insert "x" ) ] cutTable
                        |> sketch
                        |> Expect.equal "a|b;mid;c|x/|d;"
            ]
        , describe "Together"
            [ merged "two rows at one place" ( at 4, Table RowBelow ) ( at 4, Table RowBelow ) "top;#a|b/|/|/c|d;end"
            , merged "a row and a column" ( at 4, Table RowBelow ) ( at 4, Table ColumnRight ) "top;#a||b/||/c||d;end"
            , merged "typing in a column that goes" ( at 4, Table DeleteColumns ) ( at 9, Insert "x" ) "top;#|b/x|d;end"
            , merged "typing in a table that goes" ( at 4, Table DeleteTable ) ( at 9, Insert "x" ) "top;xend"
            , merged "a row added to a table that goes" ( at 4, Table DeleteTable ) ( at 4, Table RowBelow ) "top;end"
            , merged "typing below as a row is added" ( at 10, Table RowBelow ) ( at 12, Insert "x" ) "top;#a|b/c|d/|;xend"
            , merged "a new line below as a row is added" ( at 10, Table RowBelow ) ( at 12, Split ) "top;#a|b/c|d/|;;end"
            , merged "typing in the next row as one is added" ( at 4, Table RowBelow ) ( at 8, Insert "x" ) "top;#a|b/|/xc|d;end"
            , merged "typing in the next cell as a column is added" ( at 4, Table ColumnRight ) ( at 6, Insert "x" ) "top;#a||xb/c||d;end"
            , merged "typing as a table goes in" ( at 0, InsertTable { rows = 1, columns = 1 } ) ( at 4, Insert "x" ) "top;#;;#xa|b/c|d;end"
            , test "writing on in a removed row keeps it" <|
                \_ ->
                    let
                        less =
                            do [ ( at 8, Table DeleteRows ) ] sample
                    in
                    do [ ( at 8, Insert "x" ), ( Range 8 9, Remove ) ] less |> sketch |> Expect.equal "top;#a|b/|;end"
            ]
        , describe "Undo and versions"
            [ fuzz stepsFuzzer "undo brings everything back" <|
                \steps ->
                    let
                        go step ( doc, undo ) =
                            let
                                edit =
                                    act "me" step doc
                            in
                            ( edit.doc, Undo.record 0 edit.operations undo )

                        back ( doc, undo ) =
                            case Undo.undo "me" undo doc of
                                Just reversal ->
                                    back ( reversal.doc, reversal.undo )

                                Nothing ->
                                    doc
                    in
                    List.foldl go ( sample, Undo.empty ) steps |> back |> sketch |> Expect.equal (sketch sample)
            , fuzz stepsFuzzer "an earlier version can be restored" <|
                \steps ->
                    let
                        changed =
                            List.foldl (\step doc -> (act "me" step doc).doc) sample steps

                        rendered =
                            Text.rendered sample
                    in
                    Restore.restore "me" { runs = List.map (\each -> { text = each.text, attributes = each.attributes }) rendered.runs, ending = rendered.ending, gone = [] } changed
                        |> Tuple.first
                        |> sketch
                        |> Expect.equal (sketch sample)
            , fuzz3 stepsFuzzer stepsFuzzer (Fuzz.pair stepsFuzzer (Fuzz.intRange 0 4)) "words show wherever they end up, for three people who also undo" <|
                \mine theirs ( others, back ) ->
                    let
                        make site steps =
                            List.foldl
                                (\step ( doc, done, steps_ ) ->
                                    let
                                        edit =
                                            act site step doc
                                    in
                                    ( edit.doc, done ++ edit.operations, Undo.record 0 edit.operations steps_ )
                                )
                                ( sample, [], Undo.empty )
                                steps

                        ( one, fromOne, mySteps ) =
                            make "one" mine

                        ( two, fromTwo, _ ) =
                            make "two" theirs

                        ( _, fromThree, _ ) =
                            make "three" others

                        -- One hears of the others, and only then undoes.
                        takeBack left ( doc, done, state ) =
                            case ( left > 0, Undo.undo "one" state doc ) of
                                ( True, Just reversal ) ->
                                    takeBack (left - 1) ( reversal.doc, done ++ reversal.operations, reversal.undo )

                                _ ->
                                    ( doc, done )

                        ( here, undoing ) =
                            takeBack back ( Text.apply fromThree (Text.apply fromTwo one), [], mySteps )

                        there =
                            Text.apply undoing (Text.apply fromOne (Text.apply fromThree two))
                    in
                    Expect.all
                        [ \_ -> sketch there |> Expect.equal (sketch here)
                        , \_ -> letters (sketch here) |> Expect.equal (letters (Text.toString here))
                        ]
                        ()
            , fuzz3 stepsFuzzer stepsFuzzer stepFuzzer "two people always end with whole tables" <|
                \mine theirs last ->
                    let
                        make site steps =
                            List.foldl
                                (\step ( doc, done ) ->
                                    let
                                        edit =
                                            act site step doc
                                    in
                                    ( edit.doc, done ++ edit.operations )
                                )
                                ( sample, [] )
                                steps

                        ( one, fromOne ) =
                            make "one" mine

                        ( two, fromTwo ) =
                            make "two" theirs

                        joined =
                            Text.apply fromTwo one
                    in
                    Expect.all
                        [ \_ -> sketch (Text.apply fromOne two) |> Expect.equal (sketch joined)
                        , \_ -> cellsKept last joined
                        ]
                        ()
            ]
        ]


{-| All the words, whatever order the page shows them in.
-}
letters : String -> List Char
letters text =
    String.filter Char.isAlpha text |> String.toList |> List.sort


{-| Two parts with the same names. The second has a cell that is missing.
-}
cutTable : Text
cutTable =
    marked [ ( "a", "t/r/c1" ), ( "b", "t/r/c2" ), ( "mid", "" ), ( "c", "t/r/c1" ), ( "d", "t/s/c2" ) ]


merged : String -> ( Range, Action ) -> ( Range, Action ) -> String -> Test
merged name ( oneRange, one ) ( twoRange, two ) expected =
    test name <|
        \_ ->
            let
                first =
                    perform "one" oneRange one sample

                second =
                    perform "two" twoRange two sample
            in
            [ Text.apply second.operations first.doc, Text.apply first.operations second.doc ]
                |> List.map sketch
                |> Expect.equal [ expected, expected ]


{-| Writing and deleting never costs a table one of its cells, unless all of it
goes. Words written at the same moment as a row or column beside them can cut a
table in two, and then one part may go without the other.
-}
cellsKept : ( Range, Action ) -> Text -> Expect.Expectation
cellsKept (( _, action ) as step) doc =
    let
        cells current =
            Grid.grids current |> List.concatMap (\grid -> List.map (\cell -> ( grid.table, cell.row, cell.column )) grid.cells) |> Set.fromList

        tables =
            Set.map (\( table, _, _ ) -> table)

        now =
            cells (act "me" step doc).doc

        isWhole table =
            List.length (List.filter (.table >> (==) table) (Grid.grids doc)) == 1

        lost =
            Set.diff (cells doc) now |> Set.filter (\( table, _, _ ) -> isWhole table && Set.member table (tables now))
    in
    case action of
        Table _ ->
            Expect.pass

        _ ->
            Expect.equal Set.empty lost


act : String -> ( Range, Action ) -> Text -> Rich.Edit
act site ( range, action ) doc =
    let
        size =
            (Text.drawing doc).size
    in
    perform site (Range (min size range.from) (min size range.to)) action doc


stepsFuzzer : Fuzzer (List ( Range, Action ))
stepsFuzzer =
    Fuzz.listOfLengthBetween 0 6 stepFuzzer


stepFuzzer : Fuzzer ( Range, Action )
stepFuzzer =
    Fuzz.map3 (\from count action -> ( Range from (from + count), action ))
        (Fuzz.intRange 0 18)
        (Fuzz.oneOf [ Fuzz.constant 0, Fuzz.intRange 0 12 ])
        (Fuzz.oneOfValues
            [ Insert "x"
            , Insert "y\nz"
            , Split
            , Remove
            , Backspace
            , Toggle "bold"
            , ToggleBlock "bullet"
            , Paste (pastedTable [ [ "p", "q" ], [ "r", "s" ] ])
            , InsertTable { rows = 1, columns = 2 }
            , Table RowAbove
            , Table RowBelow
            , Table ColumnLeft
            , Table ColumnRight
            , Table DeleteRows
            , Table DeleteColumns
            , Table DeleteTable
            , Table HeaderRow
            ]
        )
