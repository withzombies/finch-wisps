module Copies exposing (Copy, buried, draw, expand, overlap, visible)

{-| Characters that undo brought back. A deleted character stays deleted in a
merged document, so a copy takes its place, and this keeps track of which copy
stands for what.
-}

import Operation exposing (CharId, Mark, Span, advance)
import Text.Block exposing (Block)
import Text.Draw exposing (Drawn, Stretch, drawStretches, stretches)


type alias Copy =
    { old : Span, new : CharId }


{-| Draw the text with each copy looking as its original would. A mark from
before the copy was made says nothing about the copy by lying over it, only by
lying over the original. `copies` must be oldest first.
-}
draw : List Copy -> List Block -> List Mark -> Drawn
draw copies blocks marks =
    drawStretches blocks (List.foldl (follow blocks) (stretches blocks marks) copies)


type alias Extent =
    { slot : Int, offset : Int, size : Int }


follow : List Block -> Copy -> List Stretch -> List Stretch
follow blocks copy all =
    let
        old =
            extents blocks copy.old

        new =
            extents blocks { start = copy.new, length = copy.old.length }

        move stretch =
            if stretch.mark.id.counter > copy.new.counter then
                [ stretch ]

            else
                List.foldl (\extent parts -> List.concatMap (without extent) parts) [ stretch ] new
                    ++ List.concatMap (\extent -> List.concatMap (across stretch extent) new) old
    in
    List.concatMap move all


{-| The slots of a span, which later insertions may have pulled apart.
-}
extents : List Block -> Span -> List Extent
extents blocks span =
    List.foldl
        (\block ( slot, found ) ->
            ( slot + block.size
            , case overlap (extentOf block) span of
                Just part ->
                    { slot = slot + part.start.counter - block.start.counter
                    , offset = part.start.counter - span.start.counter
                    , size = part.length
                    }
                        :: found

                Nothing ->
                    found
            )
        )
        ( 0, [] )
        blocks
        |> Tuple.second


without : Extent -> Stretch -> List Stretch
without extent stretch =
    if extent.slot >= stretch.high || extent.slot + extent.size <= stretch.low then
        [ stretch ]

    else
        [ { stretch | high = extent.slot }, { stretch | low = extent.slot + extent.size } ]
            |> List.filter (\part -> part.low < part.high)


across : Stretch -> Extent -> Extent -> List Stretch
across stretch from to =
    let
        low =
            max to.offset (from.offset + max 0 (stretch.low - from.slot))

        high =
            min (to.offset + to.size) (from.offset + min from.size (stretch.high - from.slot))
    in
    if low < high then
        [ { stretch | low = to.slot + low - to.offset, high = to.slot + high - to.offset } ]

    else
        []


{-| These characters and every copy made of them since.
-}
expand : List Copy -> List Span -> List Span
expand copies spans =
    let
        add copy found =
            found
                ++ List.filterMap
                    (\span ->
                        overlap copy.old span
                            |> Maybe.map
                                (\part ->
                                    { start = advance (part.start.counter - copy.old.start.counter) copy.new, length = part.length }
                                )
                    )
                    found
    in
    List.foldl add spans copies


{-| The parts of `spans` that are still in the text.
-}
visible : List Span -> List Block -> List Span
visible spans blocks =
    List.concatMap (\block -> List.filterMap (overlap (extentOf block)) spans)
        (List.filter (not << .deleted) blocks)


extentOf : Block -> Span
extentOf { start, size } =
    { start = start, length = size }


{-| The characters that two spans share.
-}
overlap : Span -> Span -> Maybe Span
overlap a b =
    let
        low =
            max a.start.counter b.start.counter

        high =
            min (a.start.counter + a.length) (b.start.counter + b.length)
    in
    if a.start.site == b.start.site && high > low then
        Just { start = { counter = low, site = a.start.site }, length = high - low }

    else
        Nothing


{-| The deleted characters of `spans` in document order. Ones with nothing at
all between them, not even other deleted characters, can return together.
-}
buried : List Span -> List Block -> List { start : CharId, text : String, size : Int }
buried spans blocks =
    let
        look block found =
            if block.deleted then
                List.filterMap (overlap (extentOf block)) spans
                    |> List.sortBy (.start >> .counter)
                    |> List.foldl (add block) found

            else
                found

        add block span found =
            { start = span.start
            , size = span.length
            , text = String.fromList (List.take span.length (List.drop (span.start.counter - block.start.counter) block.chars))
            }
                :: found
    in
    if List.isEmpty spans then
        []

    else
        List.reverse (List.foldl look [] blocks)
