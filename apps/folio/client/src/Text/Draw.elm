module Text.Draw exposing (Drawn, Piece, Stretch, draw, drawStretches, stretches)

{-| Works out what each character looks like. Marks are never merged or cut, so
this is done afresh for every drawing, the same way on every replica.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Operation exposing (CharId, Edge(..), Mark, advance, isNewer)
import Text.Block exposing (Block)


{-| Neighbouring visible characters by one site that look the same.
-}
type alias Piece =
    { start : CharId, text : String, size : Int, attributes : Dict String String }


type alias Drawn =
    { pieces : List Piece, ending : Dict String String }


draw : List Block -> List Mark -> Drawn
draw blocks marks =
    drawStretches blocks (stretches blocks marks)


{-| A mark and the slots it covers, from `low` up to but not including `high`.
-}
type alias Stretch =
    { low : Int, high : Int, mark : Mark }


stretches : List Block -> List Mark -> List Stretch
stretches blocks marks =
    let
        map =
            slotMap blocks
    in
    List.map (\mark -> { low = slotOf map False mark.from, high = slotOf map True mark.to, mark = mark }) marks


drawStretches : List Block -> List Stretch -> Drawn
drawStretches blocks all =
    let
        turns =
            all
                |> List.indexedMap
                    (\serial { low, high, mark } ->
                        if low >= high then
                            []

                        else
                            [ { slot = low, opens = True, serial = serial, mark = mark }
                            , { slot = high, opens = False, serial = serial, mark = mark }
                            ]
                    )
                |> List.concat
                |> List.sortBy .slot

        final =
            List.foldl drawBlock { slot = 0, turns = turns, active = [], attributes = Dict.empty, pieces = [] } blocks
                |> advanceTo (List.foldl (\block total -> total + block.size) 0 blocks)
    in
    { pieces = List.reverse final.pieces, ending = final.attributes }


type alias Turn =
    { slot : Int, opens : Bool, serial : Int, mark : Mark }


type alias Pen =
    { slot : Int
    , turns : List Turn
    , active : List Turn
    , attributes : Dict String String
    , pieces : List Piece
    }


advanceTo : Int -> Pen -> Pen
advanceTo slot pen =
    let
        go turns active =
            case turns of
                turn :: rest ->
                    if turn.slot > slot then
                        ( turns, active )

                    else if turn.opens then
                        go rest (turn :: active)

                    else
                        go rest (List.filter (\each -> each.serial /= turn.serial) active)

                [] ->
                    ( [], active )
    in
    case pen.turns of
        first :: _ ->
            if first.slot > slot then
                { pen | slot = slot }

            else
                let
                    ( turns, active ) =
                        go pen.turns pen.active
                in
                { pen | slot = slot, turns = turns, active = active, attributes = winners active }

        [] ->
            { pen | slot = slot }


winners : List Turn -> Dict String String
winners active =
    let
        keep { mark } best =
            case Dict.get mark.name best of
                Just other ->
                    if isNewer other.id mark.id then
                        best

                    else
                        Dict.insert mark.name mark best

                Nothing ->
                    Dict.insert mark.name mark best
    in
    List.foldl keep Dict.empty active
        |> Dict.foldl
            (\name mark result ->
                case mark.value of
                    Just value ->
                        Dict.insert name value result

                    Nothing ->
                        result
            )
            Dict.empty


drawBlock : Block -> Pen -> Pen
drawBlock block pen =
    drawPart block.chars block.size block pen


drawPart : List Char -> Int -> Block -> Pen -> Pen
drawPart chars left block before =
    if left <= 0 then
        before

    else
        let
            pen =
                advanceTo before.slot before

            size =
                case pen.turns of
                    turn :: _ ->
                        min left (turn.slot - pen.slot)

                    [] ->
                        left

            piece =
                { start = advance (block.size - left) block.start
                , text = String.fromList (List.take size chars)
                , size = size
                , attributes = pen.attributes
                }
        in
        if block.deleted then
            -- Its characters are never looked at, so do not walk them.
            drawPart chars (left - size) block { pen | slot = pen.slot + size }

        else
            drawPart (List.drop size chars) (left - size) block { pen | slot = pen.slot + size, pieces = piece :: pen.pieces }


type alias SlotMap =
    { sites : Dict String (Array { counter : Int, slot : Int }), total : Int }


slotMap : List Block -> SlotMap
slotMap blocks =
    let
        note block ( sites, slot ) =
            ( Dict.update block.start.site
                (\known -> Just ({ counter = block.start.counter, slot = slot } :: Maybe.withDefault [] known))
                sites
            , slot + block.size
            )

        ( found, total ) =
            List.foldl note ( Dict.empty, 0 ) blocks
    in
    { sites = Dict.map (\_ list -> Array.fromList (List.sortBy .counter list)) found, total = total }


slotOf : SlotMap -> Bool -> Edge -> Int
slotOf map closing edge =
    let
        find id =
            let
                extents =
                    Maybe.withDefault Array.empty (Dict.get id.site map.sites)

                search low high =
                    if high - low <= 1 then
                        low

                    else
                        let
                            middle =
                                (low + high) // 2
                        in
                        case Array.get middle extents of
                            Just extent ->
                                if extent.counter <= id.counter then
                                    search middle high

                                else
                                    search low middle

                            Nothing ->
                                low
            in
            Array.get (search 0 (Array.length extents)) extents
                |> Maybe.map (\extent -> extent.slot + id.counter - extent.counter)
                |> Maybe.withDefault map.total
    in
    case edge of
        Before id ->
            find id

        After id ->
            find id + 1

        End ->
            if closing then
                map.total + 1

            else
                map.total
