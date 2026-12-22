module TableEdit exposing (addBreaks, command, fill, insert)

{-| Changing the shape of a table. Rows and columns have names that no one else
will ever make, so two people adding rows at once get both.

Removing a row leaves its line breaks and says in a record that it is gone. A
row that someone was typing in at that moment comes back with their words.

-}

import Content exposing (Address)
import Cut
import Dict
import Grid exposing (Grid, Rectangle, recordKey)
import Look exposing (Range)
import Names
import Operation exposing (Operation)
import Rich exposing (Command(..), Edit)
import Style exposing (Attributes)
import Text exposing (Text)


{-| Put line breaks with these attributes in, each at a position in the document
as it is now. They must be in order.

Words that somebody types just below a table, or at the start of the next cell,
while this adds a row or column there must not end up in the new cells. They
have the same place to follow as the new line breaks, so those take greater ids.
-}
addBreaks : String -> List ( Int, Attributes ) -> Text -> ( Text, List Operation )
addBreaks site breaks doc =
    let
        -- Neighbours go in as one piece, so that rows added by two people at
        -- the same place never get mixed up.
        add ( position, _ ) runs =
            case runs of
                ( at, count ) :: earlier ->
                    if at == position then
                        ( at, count + 1 ) :: earlier

                    else
                        ( position, 1 ) :: runs

                [] ->
                    [ ( position, 1 ) ]

        insertRun ( position, count ) ( current, done ) =
            Text.splice site { position = position, removed = 0, inserted = String.repeat count "\n" } current
                |> Tuple.mapSecond (\operations -> done ++ operations)

        ( longer, inserting ) =
            List.foldl insertRun ( Text.leap doc, [] ) (List.foldl add [] breaks)

        wanted =
            List.indexedMap (\index ( position, attributes ) -> { position = position + index, size = 1, attributes = attributes }) breaks

        ( styled, styling ) =
            Style.match site Style.everyName { wanted = wanted, ending = Nothing } longer
    in
    ( styled, inserting ++ styling )


cellMark : Bool -> Address -> Attributes
cellMark header address =
    Dict.fromList
        (( "cell", Content.encode address )
            :: (if header then
                    [ ( "head", "on" ) ]

                else
                    []
               )
        )


{-| A new table with a header row, at the paragraph with the caret or after it.
-}
insert : String -> Range -> { rows : Int, columns : Int } -> Text -> Edit
insert site range size doc =
    let
        drawing =
            Text.drawing doc

        paragraph =
            Look.paragraphAt range.from drawing

        name =
            Names.make site doc

        cells =
            List.range 1 (clamp 1 100 size.rows)
                |> List.concatMap
                    (\row ->
                        List.map (\column -> cellMark (row == 1) { table = name.table 0, row = name.row row, column = column })
                            (Names.spread name (clamp 1 20 size.columns))
                    )

        ( position, above, below ) =
            if paragraph.start == paragraph.end then
                ( paragraph.start, [], [] )

            else if paragraph.end == drawing.size then
                ( paragraph.end, [ paragraph.attributes ], [] )

            else if Grid.at (paragraph.end + 1) doc /= Nothing then
                ( paragraph.end + 1, [], [ Dict.empty ] )

            else
                ( paragraph.end + 1, [], [] )

        ( done, operations ) =
            addBreaks site (List.map (Tuple.pair position) (above ++ cells ++ below)) doc

        ( plain, more ) =
            if List.isEmpty above then
                ( done, [] )

            else
                Rich.setParagraph site (Text.drawing done).size Dict.empty done

        caret =
            position + List.length above
    in
    if Grid.at range.from doc /= Nothing then
        nothing doc

    else
        { doc = plain, operations = operations ++ more, selection = Just { from = caret, to = caret } }


nothing : Text -> Edit
nothing doc =
    { doc = doc, operations = [], selection = Nothing }


command : String -> Range -> Command -> Text -> Edit
command site range wanted doc =
    case Grid.at range.from doc of
        Nothing ->
            nothing doc

        Just grid ->
            case Grid.picked { range | to = min range.to (grid.end - 1) } grid of
                Nothing ->
                    nothing doc

                Just rectangle ->
                    change site range grid rectangle wanted doc


change : String -> Range -> Grid -> Rectangle -> Command -> Text -> Edit
change site range grid rectangle wanted doc =
    let
        first =
            List.head >> Maybe.withDefault ""

        last =
            List.reverse >> first
    in
    case wanted of
        RowAbove ->
            addRow site range grid (Grid.rowStart (first rectangle.rows) grid) (first rectangle.rows) doc

        RowBelow ->
            let
                position =
                    after (last rectangle.rows) grid.order
                        |> Maybe.map (\row -> Grid.rowStart row grid)
                        |> Maybe.withDefault grid.end
            in
            addRow site range grid position "" doc

        NextRow ->
            addRow site { from = grid.start, to = grid.start } grid grid.end "" doc

        ColumnLeft ->
            let
                right =
                    first rectangle.columns
            in
            addColumn site range grid (before right grid.names) (Just right) doc

        ColumnRight ->
            let
                left =
                    last rectangle.columns
            in
            addColumn site range grid left (after left grid.names) doc

        DeleteRows ->
            if List.length rectangle.rows == List.length grid.rows then
                deleteTable site grid doc

            else
                hide site grid (\cell -> List.member cell.row rectangle.rows) rectangle.rows range doc

        DeleteColumns ->
            if List.length rectangle.columns == List.length grid.columns then
                deleteTable site grid doc

            else
                hide site grid (\cell -> List.member cell.column rectangle.columns) rectangle.columns range doc

        DeleteTable ->
            deleteTable site grid doc

        HeaderRow ->
            let
                top =
                    first grid.rows

                turn cell ( current, done ) =
                    Text.format site
                        { position = cell.paragraph.end
                        , count = 1
                        , name = "head"
                        , value =
                            if grid.header then
                                Nothing

                            else
                                Just "on"
                        , grows = False
                        }
                        current
                        |> Tuple.mapSecond (\operations -> done ++ operations)

                ( done_, all ) =
                    List.foldl turn ( doc, [] ) (List.filter (\cell -> cell.row == top) grid.cells)
            in
            { doc = done_, operations = all, selection = Nothing }


after : String -> List String -> Maybe String
after name list =
    case list of
        one :: rest ->
            if one == name then
                List.head rest

            else
                after name rest

        [] ->
            Nothing


before : String -> List String -> String
before name list =
    after name (List.reverse list) |> Maybe.withDefault ""


{-| `below` is the row that will follow. If it was the header, the new row is.
-}
addRow : String -> Range -> Grid -> Int -> String -> Text -> Edit
addRow site range grid position below doc =
    let
        row =
            (Names.make site doc).row 0

        isHeader =
            grid.header && List.head grid.rows == Just below

        look column =
            List.filter (\cell -> cell.column == column) grid.cells
                |> List.head
                |> Maybe.andThen (.paragraph >> .attributes >> Dict.get "align")

        breaks =
            List.map
                (\column ->
                    ( position
                    , cellMark isHeader { table = grid.table, row = row, column = column } |> Dict.update "align" (always (look column))
                    )
                )
                grid.columns

        ( demoted, demoting ) =
            if isHeader then
                List.foldl
                    (\cell ( current, done ) ->
                        Text.format site { position = cell.paragraph.end, count = 1, name = "head", value = Nothing, grows = False } current
                            |> Tuple.mapSecond (\operations -> done ++ operations)
                    )
                    ( doc, [] )
                    (List.filter (\cell -> cell.row == below) grid.cells)

            else
                ( doc, [] )

        ( done_, adding ) =
            addBreaks site breaks demoted

        -- The caret stays in its column. The new cells are one break each.
        caret =
            case Grid.cellAt range.from grid of
                Just { column } ->
                    position + List.length (List.filter (\name -> name < column) grid.columns)

                Nothing ->
                    position
    in
    { doc = done_, operations = demoting ++ adding, selection = Just { from = caret, to = caret } }


addColumn : String -> Range -> Grid -> String -> Maybe String -> Text -> Edit
addColumn site range grid left right doc =
    case Names.between ((Names.make site doc).tail 0) left right of
        Just column ->
            if List.length grid.names >= 50 then
                nothing doc

            else
                let
                    here =
                        Grid.cellAt range.from grid |> Maybe.map .row |> Maybe.withDefault ""

                    spots =
                        List.map
                            (\row ->
                                ( Grid.spot row column grid
                                , ( row, cellMark (grid.header && List.head grid.rows == Just row) { table = grid.table, row = row, column = column } )
                                )
                            )
                            grid.rows
                            |> List.sortBy Tuple.first

                    ( done_, operations ) =
                        addBreaks site (List.map (Tuple.mapSecond Tuple.second) spots) doc

                    caret =
                        List.indexedMap (\index ( position, ( row, _ ) ) -> ( row, position + index )) spots
                            |> List.filter (Tuple.first >> (==) here)
                            |> List.head
                            |> Maybe.map (\( _, position ) -> { from = position, to = position })
                in
                { doc = done_, operations = operations, selection = caret }

        Nothing ->
            nothing doc


{-| Empty some cells and record that their row or column is gone.
-}
hide : String -> Grid -> (Grid.Cell -> Bool) -> List String -> Range -> Text -> Edit
hide site grid isGone lines range doc =
    let
        ( lost, left ) =
            List.partition isGone (List.filter (\cell -> List.member cell.row grid.rows && List.member cell.column grid.columns) grid.cells)

        cleared =
            List.foldr
                (\{ paragraph } state -> Cut.dropText site { from = paragraph.start, to = paragraph.end } state)
                { doc = doc, operations = [], position = 0 }
                lost

        flagged =
            List.foldl
                (\name state ->
                    let
                        ( next, operations ) =
                            Text.put site (recordKey grid.table name) (Just "yes") state.doc
                    in
                    { state | doc = next, operations = state.operations ++ operations }
                )
                cleared
                lines

        -- The caret goes to the nearest cell that is left, and those before it
        -- moved up by what was deleted.
        target =
            List.sortBy (\{ paragraph } -> abs (paragraph.start - range.from)) left
                |> List.head
                |> Maybe.map (.paragraph >> .start)
                |> Maybe.withDefault grid.start

        shift =
            List.filter (\{ paragraph } -> paragraph.end < target) lost
                |> List.map (\{ paragraph } -> paragraph.end - paragraph.start)
                |> List.sum
    in
    { doc = flagged.doc, operations = flagged.operations, selection = Just { from = target - shift, to = target - shift } }


deleteTable : String -> Grid -> Text -> Edit
deleteTable site grid doc =
    let
        cleared =
            Cut.clear site { from = grid.start, to = grid.end } doc
    in
    { doc = cleared.doc, operations = cleared.operations, selection = Just { from = grid.start, to = grid.start } }


{-| Make the missing cell that someone wants to write in. The table is the one
that `near` is in, because a table that was cut in two has its name twice.
-}
fill : String -> Int -> String -> Text -> Edit
fill site near mark doc =
    case Maybe.map2 Tuple.pair (Content.address mark) (Grid.at near doc) of
        Just ( address, grid ) ->
            let
                position =
                    Grid.spot address.row address.column grid

                ( done, operations ) =
                    addBreaks site [ ( position, cellMark (grid.header && List.head grid.rows == Just address.row) address ) ] doc
            in
            if address.table == grid.table && List.member address.row grid.rows && List.member address.column grid.columns then
                { doc = done, operations = operations, selection = Just { from = position, to = position } }

            else
                nothing doc

        Nothing ->
            nothing doc
