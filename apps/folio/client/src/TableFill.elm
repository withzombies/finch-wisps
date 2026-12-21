module TableFill exposing (breaksOf, fillFrom, unique, withoutCell)

{-| Pasting a table over the cells of another.
-}

import Content
import Dict
import Grid exposing (Grid)
import Look exposing (Range)
import Operation exposing (Operation)
import Rich exposing (Action(..), Edit, Pasted)
import Style
import TableEdit
import Text exposing (Text)


withoutCell : Style.Attributes -> Style.Attributes
withoutCell =
    Dict.remove "cell" >> Dict.remove "head"


type alias Run =
    { text : String, attributes : Style.Attributes }


breaksOf : Pasted -> List Run
breaksOf pasted =
    List.filter (.text >> String.contains "\n") pasted.runs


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
                    case Grid.at grid.start current of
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
                    case Grid.at grid.start current |> Maybe.andThen (cellAt (top + cell.row) (left + cell.column)) of
                        Just mark ->
                            write site grid.start mark cell.content ( current, done )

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


{-| Replace what is in a cell of the table that starts at `near`. Its paragraphs
need not be next to each other, so each goes by itself.
-}
write : String -> Int -> String -> Pasted -> ( Text, List Operation ) -> ( Text, List Operation )
write site near mark content ( doc, done ) =
    let
        paragraphs current =
            case Grid.at near current of
                Just grid ->
                    List.filter (\cell -> Content.encode { table = grid.table, row = cell.row, column = cell.column } == mark) grid.cells
                        |> List.map .paragraph

                Nothing ->
                    []

        made =
            if List.isEmpty (paragraphs doc) then
                TableEdit.fill site near mark doc

            else
                { doc = doc, operations = [], selection = Nothing }

        drop paragraph ( current, operations ) =
            Text.splice site { position = paragraph.start, removed = paragraph.end + 1 - paragraph.start, inserted = "" } current
                |> Tuple.mapSecond (\more -> operations ++ more)
    in
    case paragraphs made.doc of
        first :: rest ->
            let
                ( shorter, dropping ) =
                    List.foldr drop ( made.doc, [] ) rest

                edit =
                    Rich.perform site Dict.empty (Range first.start first.end) (Paste content) shorter
            in
            ( edit.doc, done ++ made.operations ++ dropping ++ edit.operations )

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
