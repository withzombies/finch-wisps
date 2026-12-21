module Tables exposing (perform)

{-| Every editing command starts here. Those that have nothing to do with a
table go on to Rich, and so do the parts of the others that stay in one cell.
-}

import Content
import Cut
import Dict exposing (Dict)
import Grid exposing (Grid)
import Look exposing (Range)
import Operation exposing (Operation)
import Rich exposing (Action(..), Edit, Pasted)
import Style
import TableEdit
import Text exposing (Text)


perform : String -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
perform site typing range action doc =
    case action of
        InsertTable size ->
            TableEdit.insert site range size doc

        Table command ->
            TableEdit.command site range command doc

        FillCell mark ->
            TableEdit.fill site mark doc

        Drop pasted ->
            let
                edit =
                    perform site typing range (Paste pasted) doc
            in
            { edit | selection = Nothing }

        Paste pasted ->
            paste site typing range pasted doc |> revive site

        Insert _ ->
            if range.from == range.to || isSimple range doc then
                Rich.perform site typing range action doc |> revive site

            else
                afterClearing site range doc (\here -> Rich.perform site typing here action) |> revive site

        _ ->
            if isSimple range doc then
                if action == Split && range == Range 0 0 && inCell 0 doc then
                    lineAbove site doc

                else
                    Rich.perform site typing range action doc

            else
                across site typing range action doc


{-| Whether all a selection touches is in one cell, or in no table at all.
-}
isSimple : Range -> Text -> Bool
isSimple range doc =
    case touched range doc of
        first :: rest ->
            List.all (\paragraph -> Dict.get "cell" paragraph.attributes == Dict.get "cell" first.attributes) rest

        [] ->
            True


touched : Range -> Text -> List Look.Paragraph
touched range doc =
    Look.paragraphs (Text.drawing doc)
        |> List.filter (\paragraph -> paragraph.end >= range.from && paragraph.start <= range.to)


inCell : Int -> Text -> Bool
inCell position doc =
    Dict.member "cell" (Look.paragraphAt position (Text.drawing doc)).attributes


afterClearing : String -> Range -> Text -> (Range -> Text -> Edit) -> Edit
afterClearing site range doc next =
    let
        cleared =
            Cut.clear site range doc

        edit =
            next (Range cleared.position cleared.position) cleared.doc
    in
    { edit | operations = cleared.operations ++ edit.operations }


across : String -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
across site typing range action doc =
    case action of
        Split ->
            afterClearing site range doc (\here -> Rich.perform site typing here Split)

        Backspace ->
            let
                paragraph =
                    Look.paragraphAt range.to (Text.drawing doc)

                styled =
                    Dict.member "block" paragraph.attributes || Dict.member "indent" paragraph.attributes
            in
            if paragraph.start == range.to && styled then
                Rich.perform site typing range Backspace doc

            else
                erase site range doc

        Remove ->
            erase site range doc

        _ ->
            case Grid.at range.from doc |> Maybe.andThen (\grid -> Maybe.map (cellRanges grid) (Grid.picked range grid)) of
                Just ranges ->
                    eachCell site typing ranges (settled ranges action doc) doc

                Nothing ->
                    Rich.perform site typing range action doc


erase : String -> Range -> Text -> Edit
erase site range doc =
    let
        cleared =
            Cut.clear site range doc
    in
    { doc = cleared.doc, operations = cleared.operations, selection = Just (Range cleared.position cleared.position) }


cellRanges : Grid -> Grid.Rectangle -> List Range
cellRanges grid { rows, columns } =
    List.filter (\cell -> List.member cell.row rows && List.member cell.column columns) grid.cells
        |> List.map (\{ paragraph } -> Range paragraph.start paragraph.end)


eachCell : String -> Dict String (Maybe String) -> List Range -> Action -> Text -> Edit
eachCell site typing ranges action doc =
    let
        -- None of these commands moves any text.
        step range ( current, done ) =
            let
                edit =
                    Rich.perform site typing range action current
            in
            ( edit.doc, done ++ edit.operations )

        ( styled, operations ) =
            List.foldl step ( doc, [] ) ranges
    in
    { doc = styled, operations = operations, selection = Nothing }


{-| A command that turns something on or off must do the same in every cell.
-}
settled : List Range -> Action -> Text -> Action
settled ranges action doc =
    let
        drawing =
            Text.drawing doc

        looks =
            List.map (\range -> Look.look range drawing) ranges

        written =
            List.filter (\( range, _ ) -> range.to > range.from) (List.map2 Tuple.pair ranges looks) |> List.map Tuple.second

        unless on value =
            if on then
                Nothing

            else
                Just value
    in
    case action of
        Toggle name ->
            Set name (unless (List.all (.inline >> Dict.member name) written) "on")

        ToggleBlock value ->
            SetBlock "block" (unless (List.all (.paragraph >> Dict.get "block" >> (==) (Just value)) looks) value)

        _ ->
            action


{-| Enter at the very start of a document that begins with a table makes room
above it, which there is no other way to get.
-}
lineAbove : String -> Text -> Edit
lineAbove site doc =
    let
        ( done, operations ) =
            TableEdit.addBreaks site [ ( 0, Dict.empty ) ] doc
    in
    { doc = done, operations = operations, selection = Just (Range 0 0) }


{-| Someone who writes in a row that was removed meanwhile wants to keep it.
-}
revive : String -> Edit -> Edit
revive site edit =
    case ( Text.entries "table/" edit.doc, edit.selection ) of
        ( _ :: _, Just { from } ) ->
            case Dict.get "cell" (Look.paragraphAt from (Text.drawing edit.doc)).attributes |> Maybe.andThen Content.address of
                Just { table, row, column } ->
                    let
                        keys =
                            List.map (Grid.recordKey table) [ table, row, column ]

                        clear entry ( doc, done ) =
                            Text.put site entry.key Nothing doc |> Tuple.mapSecond (\operations -> done ++ operations)

                        ( doc_, operations_ ) =
                            Text.entries "table/" edit.doc
                                |> List.filter (\entry -> List.member entry.key keys)
                                |> List.foldl clear ( edit.doc, edit.operations )
                    in
                    { edit | doc = doc_, operations = operations_ }

                Nothing ->
                    edit

        _ ->
            edit



-- PASTING


paste : String -> Dict String (Maybe String) -> Range -> Pasted -> Text -> Edit
paste site typing range pasted doc =
    if not (isSimple range doc) then
        afterClearing site range doc (\here current -> paste site typing here pasted current)

    else
        let
            addresses =
                breaksOf pasted |> List.map (.attributes >> Dict.get "cell" >> Maybe.andThen Content.address)

            target =
                Look.paragraphAt range.from (Text.drawing doc)

            base =
                Rich.perform site typing range
        in
        if List.all ((==) Nothing) addresses then
            base (Paste pasted) doc

        else if Dict.member "cell" target.attributes then
            if isLoneTable pasted && List.length addresses <= 400 then
                afterClearing site range doc (\here current -> fillFrom site here.from pasted current)

            else
                base (Paste { runs = List.map (\run -> { run | attributes = withoutCell run.attributes }) pasted.runs, ending = withoutCell pasted.ending }) doc

        else
            let
                fresh =
                    renamed (TableEdit.names site doc) pasted

                -- Text before the caret must not end up in the first cell.
                apart =
                    if range.from > target.start && List.head addresses /= Just Nothing then
                        [ { text = "\n", attributes = target.attributes } ]

                    else
                        []
            in
            base (Paste { fresh | runs = apart ++ fresh.runs }) doc


withoutCell : Style.Attributes -> Style.Attributes
withoutCell =
    Dict.remove "cell" >> Dict.remove "head"


type alias Run =
    { text : String, attributes : Style.Attributes }


breaksOf : Pasted -> List Run
breaksOf pasted =
    List.filter (.text >> String.contains "\n") pasted.runs


isLoneTable : Pasted -> Bool
isLoneTable pasted =
    let
        tables =
            breaksOf pasted |> List.map (.attributes >> Dict.get "cell" >> Maybe.andThen Content.address >> Maybe.map .table)

        endsWithBreak =
            List.reverse pasted.runs |> List.head |> Maybe.map (.text >> String.endsWith "\n") |> Maybe.withDefault False
    in
    endsWithBreak && List.all ((==) (Maybe.withDefault Nothing (List.head tables))) tables


{-| Tables that arrive get names of their own, so that a copy of a table is never
taken for a part of it.
-}
renamed : TableEdit.Names -> Pasted -> Pasted
renamed names pasted =
    let
        addresses =
            List.filterMap (.attributes >> Dict.get "cell" >> Maybe.andThen Content.address) (breaksOf pasted)

        index list =
            List.indexedMap (\number name -> ( name, number )) (unique list) |> Dict.fromList

        tables =
            index (List.map .table addresses)

        rows =
            index (List.map (\each -> each.table ++ "/" ++ each.row) addresses)

        columns =
            List.map
                (\table ->
                    let
                        mine =
                            List.filter (\each -> each.table == table) addresses |> List.map .column |> unique |> List.sort
                    in
                    ( table, Dict.fromList (List.map2 Tuple.pair mine (TableEdit.spread names (List.length mine))) )
                )
                (Dict.keys tables)
                |> Dict.fromList

        rename { table, row, column } =
            Maybe.map3 (\a b c -> Content.encode { table = names.table a, row = names.row b, column = c })
                (Dict.get table tables)
                (Dict.get (table ++ "/" ++ row) rows)
                (Dict.get table columns |> Maybe.andThen (Dict.get column))

        fix run =
            { run | attributes = Dict.update "cell" (Maybe.andThen Content.address >> Maybe.andThen rename) run.attributes }
    in
    { runs = List.map fix pasted.runs, ending = withoutCell pasted.ending }


unique : List String -> List String
unique list =
    Dict.fromList (List.reverse (List.indexedMap (\index name -> ( name, index )) list))
        |> Dict.toList
        |> List.sortBy Tuple.second
        |> List.map Tuple.first


{-| Spread a copied table over the cells from the one with the caret on, adding
rows and columns where there are too few.
-}
fillFrom : String -> Int -> Pasted -> Text -> Edit
fillFrom site position pasted doc =
    case Grid.at position doc |> Maybe.andThen (\grid -> Maybe.map (Tuple.pair grid) (Grid.cellAt position grid)) of
        Nothing ->
            { doc = doc, operations = [], selection = Nothing }

        Just ( grid, start ) ->
            let
                contents =
                    cellsOf pasted

                size =
                    List.foldl (\cell most -> { rows = max most.rows (cell.row + 1), columns = max most.columns (cell.column + 1) }) { rows = 0, columns = 0 } contents

                skipped names name =
                    List.length (untilName name names)

                top =
                    skipped grid.rows start.row

                left =
                    skipped grid.columns start.column

                grow command field wanted ( current, done ) =
                    case Grid.named grid.table current of
                        Just now ->
                            if List.length (field now) < wanted then
                                let
                                    edit =
                                        TableEdit.command site (Range (now.end - 1) (now.end - 1)) command current
                                in
                                if List.isEmpty edit.operations then
                                    ( current, done )

                                else
                                    grow command field wanted ( edit.doc, done ++ edit.operations )

                            else
                                ( current, done )

                        Nothing ->
                            ( current, done )

                grown =
                    ( doc, [] )
                        |> grow Rich.ColumnRight .columns (left + size.columns)
                        |> grow Rich.RowBelow .rows (top + size.rows)

                place cell ( current, done ) =
                    case Grid.named grid.table current |> Maybe.andThen (cellAt (top + cell.row) (left + cell.column)) of
                        Just mark ->
                            write site mark cell.content ( current, done )

                        Nothing ->
                            ( current, done )

                ( written, operations ) =
                    List.foldl place grown contents
            in
            { doc = written, operations = operations, selection = Just (Range position position) }


untilName : String -> List String -> List String
untilName name names =
    case names of
        one :: rest ->
            if one == name then
                []

            else
                one :: untilName name rest

        [] ->
            []


cellAt : Int -> Int -> Grid -> Maybe String
cellAt row column grid =
    Maybe.map2 (\r c -> Content.encode { table = grid.table, row = r, column = c })
        (List.head (List.drop row grid.rows))
        (List.head (List.drop column grid.columns))


{-| Replace what is in a cell.
-}
write : String -> String -> Pasted -> ( Text, List Operation ) -> ( Text, List Operation )
write site mark content ( doc, done ) =
    let
        ranges current =
            Look.paragraphs (Text.drawing current)
                |> List.filter (\paragraph -> Dict.get "cell" paragraph.attributes == Just mark)

        made =
            if List.isEmpty (ranges doc) then
                TableEdit.fill site mark doc

            else
                { doc = doc, operations = [], selection = Nothing }
    in
    case ranges made.doc of
        first :: rest ->
            let
                edit =
                    Rich.perform site Dict.empty (Range first.start (List.foldl (\each _ -> each.end) first.end rest)) (Paste content) made.doc
            in
            ( edit.doc, done ++ made.operations ++ edit.operations )

        [] ->
            ( doc, done )


{-| The contents of a copied table by row and column number.
-}
cellsOf : Pasted -> List { row : Int, column : Int, content : Pasted }
cellsOf pasted =
    let
        addresses =
            List.filterMap (.attributes >> Dict.get "cell" >> Maybe.andThen Content.address) (breaksOf pasted)

        rows =
            unique (List.map .row addresses)

        columns =
            List.sort (unique (List.map .column addresses))

        step run ( waiting, done ) =
            if String.contains "\n" run.text then
                case Dict.get "cell" run.attributes |> Maybe.andThen Content.address of
                    Just { row, column } ->
                        let
                            place =
                                ( List.length (untilName row rows), List.length (untilName column columns) )

                            ending =
                                withoutCell run.attributes

                            add known =
                                case known of
                                    Just before ->
                                        Just { runs = before.runs ++ { text = "\n", attributes = before.ending } :: List.reverse waiting, ending = ending }

                                    Nothing ->
                                        Just { runs = List.reverse waiting, ending = ending }
                        in
                        ( [], Dict.update place add done )

                    Nothing ->
                        ( [], done )

            else
                ( run :: waiting, done )
    in
    List.foldl step ( [], Dict.empty ) pasted.runs
        |> Tuple.second
        |> Dict.toList
        |> List.map (\( ( row, column ), content ) -> { row = row, column = column, content = content })
