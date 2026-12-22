module Grid exposing (Cell, Grid, Rectangle, at, cellAt, grids, picked, ranges, recordKey, removed, rowStart, spot)

{-| Where the tables in a document are, worked out from what each paragraph says
about itself. Nothing else is stored, so there is no history in which a table is
damaged: whatever the marks say gives whole rows of cells.

The page draws by the same rules in editor/grid.js and the server exports by
them in src/model/layout.finch, where they are listed. The three must agree.

-}

import Content exposing (Address)
import Dict exposing (Dict)
import Look exposing (Paragraph, Range)
import Set exposing (Set)
import Text exposing (Text)


{-| `end` is just after the last line break. `order` and `names` have every row
and column. `rows` and `columns` have those on show, in the order they are drawn.
`cells` has one entry for each paragraph, in document order.
-}
type alias Grid =
    { table : String
    , start : Int
    , end : Int
    , order : List String
    , names : List String
    , rows : List String
    , columns : List String
    , cells : List Cell
    , header : Bool
    }


type alias Cell =
    { row : String, column : String, paragraph : Paragraph }


type alias Rectangle =
    { rows : List String, columns : List String }


maxColumns : Int
maxColumns =
    50


{-| The record that says a row, a column or a whole table was removed.
-}
recordKey : String -> String -> String
recordKey table name =
    "table/" ++ table ++ "/gone/" ++ name


removed : Text -> List String
removed doc =
    Text.entries "table/" doc |> List.map .key


grids : Text -> List Grid
grids doc =
    let
        gone =
            Set.fromList (removed doc)

        place paragraph ( open, done ) =
            case Dict.get "cell" paragraph.attributes |> Maybe.andThen Content.address of
                Just address ->
                    case open of
                        ( first, _ ) :: _ ->
                            if first.table == address.table then
                                ( ( address, paragraph ) :: open, done )

                            else
                                ( [ ( address, paragraph ) ], open :: done )

                        [] ->
                            ( [ ( address, paragraph ) ], done )

                Nothing ->
                    ( []
                    , if List.isEmpty open then
                        done

                      else
                        open :: done
                    )

        ( last, earlier ) =
            List.foldl place ( [], [] ) (Look.paragraphs (Text.drawing doc))
    in
    List.reverse (last :: earlier) |> List.filterMap (List.reverse >> build gone)


build : Set String -> List ( Address, Paragraph ) -> Maybe Grid
build gone found =
    case found of
        [] ->
            Nothing

        ( { table }, first ) :: _ ->
            let
                order =
                    unique (List.map (Tuple.first >> .row) found)

                names =
                    List.map (Tuple.first >> .column) found |> Set.fromList |> Set.toList

                known =
                    List.take maxColumns names

                lastKnown =
                    List.foldl always "" (List.reverse known |> List.take 1)

                fold column =
                    -- Names sort in the order of the columns.
                    if column > lastKnown then
                        lastKnown

                    else
                        column

                cells =
                    List.map (\( address, paragraph ) -> { row = address.row, column = fold address.column, paragraph = paragraph }) found

                written =
                    List.filter (\cell -> cell.paragraph.end > cell.paragraph.start) cells

                shown field name =
                    not (Set.member (recordKey table name) gone) || List.any (field >> (==) name) written

                hidden =
                    Set.member (recordKey table table) gone && List.isEmpty written

                rows =
                    if hidden then
                        []

                    else
                        List.filter (shown .row) order

                columns =
                    if hidden then
                        []

                    else
                        List.filter (shown .column) known
            in
            Just
                { table = table
                , start = first.start
                , end = List.foldl (\( _, paragraph ) _ -> paragraph.end + 1) 0 found
                , order = order
                , names = known
                , rows = rows
                , columns = columns
                , cells = cells
                , header = List.any (\cell -> List.head rows == Just cell.row && Dict.member "head" cell.paragraph.attributes) cells
                }


unique : List String -> List String
unique names =
    List.foldl
        (\name ( seen, done ) ->
            if Set.member name seen then
                ( seen, done )

            else
                ( Set.insert name seen, name :: done )
        )
        ( Set.empty, [] )
        names
        |> Tuple.second
        |> List.reverse


{-| The table that a position is in.
-}
at : Int -> Text -> Maybe Grid
at position doc =
    grids doc
        |> List.filter (\grid -> grid.start <= position && position < grid.end)
        |> List.head


cellAt : Int -> Grid -> Maybe Cell
cellAt position grid =
    List.head (List.filter (\cell -> position <= cell.paragraph.end) grid.cells)


{-| The block of cells between the two ends of a selection. When that is all in
one cell there is one row and one column.
-}
picked : Range -> Grid -> Maybe Rectangle
picked range grid =
    if range.from < grid.start || range.to >= grid.end then
        Nothing

    else
        Maybe.map2
            (\first last ->
                { rows = between first.row last.row grid.rows
                , columns = between first.column last.column grid.columns
                }
            )
            (cellAt range.from grid)
            (cellAt range.to grid)


{-| The text of each cell in a block, one paragraph at a time.
-}
ranges : Grid -> Rectangle -> List Range
ranges grid { rows, columns } =
    List.filter (\cell -> List.member cell.row rows && List.member cell.column columns) grid.cells
        |> List.map (\{ paragraph } -> { from = paragraph.start, to = paragraph.end })


between : String -> String -> List String -> List String
between one other names =
    let
        places =
            List.indexedMap Tuple.pair names
                |> List.filter (\( _, name ) -> name == one || name == other)
                |> List.map Tuple.first
    in
    case ( List.minimum places, List.maximum places ) of
        ( Just low, Just high ) ->
            List.take (high - low + 1) (List.drop low names)

        _ ->
            []


{-| Where a new line break has to go to become a cell of `row` and come after
the cells to its left.
-}
spot : String -> String -> Grid -> Int
spot row column grid =
    let
        here =
            List.filter (\cell -> cell.row == row) grid.cells

        left =
            List.filter (\cell -> cell.column <= column) here
    in
    case List.reverse left of
        cell :: _ ->
            cell.paragraph.end + 1

        [] ->
            rowStart row grid


rowStart : String -> Grid -> Int
rowStart row grid =
    List.filter (\cell -> cell.row == row) grid.cells
        |> List.head
        |> Maybe.map (.paragraph >> .start)
        |> Maybe.withDefault grid.end
