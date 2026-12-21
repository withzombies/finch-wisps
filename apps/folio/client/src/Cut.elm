module Cut exposing (Cleared, clear, dropText)

{-| Deleting a selection that reaches into or out of a table.

A cell exists because a line break says so, so deleting that line break would
move the words around it into a neighbouring cell. It stays unless the whole
table goes. A paragraph is not joined to a table that follows it either.

-}

import Dict
import Grid exposing (Grid)
import Look exposing (Paragraph, Range)
import Operation exposing (Operation)
import Rich
import Set
import Style exposing (Attributes)
import Text exposing (Text)


type alias Cleared =
    { doc : Text, operations : List Operation, position : Int }


clear : String -> Range -> Text -> Cleared
clear site range doc =
    let
        all =
            Grid.grids doc

        paragraphs =
            Look.paragraphs (Text.drawing doc)

        -- One line break is what Backspace or Delete at the edge of a cell would
        -- take. Any more than that and cells were selected.
        block =
            if range.to - range.from < 2 then
                []

            else
                blocks

        blocks =
            List.filterMap (\grid -> Maybe.map (\rectangle -> ( grid, rectangle )) (Grid.picked range grid)) all
                |> List.filter (\( _, { rows, columns } ) -> List.length rows * List.length columns > 1)
    in
    case block of
        ( grid, rectangle ) :: _ ->
            let
                inside =
                    List.filter (\cell -> List.member cell.row rectangle.rows && List.member cell.column rectangle.columns) grid.cells

                first =
                    List.head inside |> Maybe.map (.paragraph >> .start) |> Maybe.withDefault range.from

                cuts =
                    List.map (.paragraph >> (\{ start, end } -> { from = start, to = end })) inside
                        |> joinCells grid
            in
            { doc = doc, operations = [], position = first } |> run site cuts []

        [] ->
            let
                whole =
                    List.filter (\grid -> range.from <= grid.start && grid.end <= range.to) all

                plan =
                    planned range (List.map .table whole |> Set.fromList) paragraphs
            in
            { doc = doc, operations = [], position = range.from }
                |> run site plan.cuts plan.looks
                |> flag site (List.map (\grid -> Grid.recordKey grid.table grid.table) whole)


{-| Paragraphs of one cell that follow each other become one.
-}
joinCells : Grid -> List Range -> List Range
joinCells grid ranges =
    let
        cellOf position =
            Grid.cellAt position grid |> Maybe.map (\cell -> ( cell.row, cell.column ))

        add range done =
            case done of
                last :: earlier ->
                    if last.to + 1 == range.from && cellOf last.to == cellOf range.from then
                        { from = last.from, to = range.to } :: earlier

                    else
                        range :: done

                [] ->
                    [ range ]
    in
    List.reverse (List.foldl add [] ranges)


type alias Plan =
    { cuts : List Range, looks : List ( Int, Attributes ) }


{-| Which stretches to delete, and which line breaks take the look of a paragraph
that was joined to theirs.
-}
planned : Range -> Set.Set String -> List Paragraph -> Plan
planned range whole paragraphs =
    let
        touched =
            List.filter (\paragraph -> paragraph.end >= range.from && paragraph.start <= range.to) paragraphs

        cellOf paragraph =
            Dict.get "cell" paragraph.attributes
                |> Maybe.andThen
                    (\cell ->
                        if Set.member (String.split "/" cell |> List.head |> Maybe.withDefault "") whole then
                            Nothing

                        else
                            Just cell
                    )

        go list chain plan =
            case list of
                [] ->
                    plan

                paragraph :: later ->
                    let
                        open =
                            chain.open || paragraph.start < range.from

                        look =
                            Maybe.withDefault paragraph.attributes chain.look

                        joins =
                            case List.head later of
                                Nothing ->
                                    False

                                Just next ->
                                    (paragraph.end < range.to)
                                        && (cellOf paragraph == cellOf next || (cellOf paragraph == Nothing && not open))

                        cut =
                            { from = max range.from paragraph.start
                            , to =
                                if joins then
                                    paragraph.end + 1

                                else
                                    min range.to paragraph.end
                            }

                        with =
                            { plan
                                | cuts =
                                    if cut.to > cut.from then
                                        cut :: plan.cuts

                                    else
                                        plan.cuts
                            }
                    in
                    if joins then
                        go later { open = open, look = Just look } with

                    else
                        go later
                            { open = False, look = Nothing }
                            { with
                                | looks =
                                    if open && look /= paragraph.attributes then
                                        ( paragraph.end, look ) :: with.looks

                                    else
                                        with.looks
                            }

        found =
            go touched { open = False, look = Nothing } { cuts = [], looks = [] }
    in
    { found | cuts = List.reverse found.cuts }


run : String -> List Range -> List ( Int, Attributes ) -> Cleared -> Cleared
run site cuts looks start =
    let
        style ( end, attributes ) state =
            Rich.setParagraph site end attributes state.doc |> into state
    in
    -- The looks go first, while the positions still hold.
    List.foldr (\cut state -> dropText site cut state) (List.foldl style start looks) cuts


dropText : String -> Range -> Cleared -> Cleared
dropText site cut state =
    if cut.to > cut.from then
        Text.splice site { position = cut.from, removed = cut.to - cut.from, inserted = "" } state.doc |> into state

    else
        state


flag : String -> List String -> Cleared -> Cleared
flag site keys start =
    List.foldl (\key state -> Text.put site key (Just "yes") state.doc |> into state) start keys


into : Cleared -> ( Text, List Operation ) -> Cleared
into state ( doc, operations ) =
    { state | doc = doc, operations = state.operations ++ operations }
