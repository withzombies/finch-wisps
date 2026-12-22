module Proposed exposing (exactly, lawful, match, stillProposed)

{-| What someone who may only suggest can do to a document, matching
`permitsBatch` in src/model/suggestions.finch, and how undo puts suggestions back.
-}

import Access exposing (Role(..))
import Array
import Claims exposing (Board, Kind(..), cut, kindOf, markName, newName, read, shown)
import Copies exposing (overlap)
import Dict exposing (Dict)
import Operation exposing (Edge(..), Operation, Span, advance, scalars)
import Style
import Text exposing (Text)
import Text.Block as Block


{-| Whether the server would take all of these from someone with a role. From a
commenter, every inserted character must be claimed as a suggestion, and
everything deleted must still be a proposal of theirs. `doc` has the operations
already.
-}
lawful : Role -> (String -> Bool) -> Text -> List Operation -> Bool
lawful role mine doc operations =
    let
        others =
            List.filter (not << Access.permits role) operations

        fits op =
            case op.change of
                Operation.SetMark mark ->
                    case ( kindOf mark.name, mark.from, mark.to ) of
                        ( Just ( Insertion, suggestion ), _, _ ) ->
                            mark.value /= Nothing && mine suggestion

                        ( Nothing, Before low, After high ) ->
                            -- The look of new text.
                            List.member mark.name Style.everyName
                                && (low.site == high.site)
                                && List.any (holds { start = low, length = high.counter - low.counter + 1 }) (join inserted)

                        _ ->
                            False

                Operation.Put _ _ _ ->
                    False

                _ ->
                    True

        inserted =
            operations
                |> List.filterMap
                    (\op ->
                        case op.change of
                            Operation.Insert id _ text ->
                                Just { start = id, length = scalars text }

                            _ ->
                                Nothing
                    )

        claimed =
            operations
                |> List.filterMap
                    (\op ->
                        case op.change of
                            Operation.SetMark mark ->
                                case ( kindOf mark.name, mark.from, mark.to ) of
                                    ( Just ( Insertion, _ ), Before low, After high ) ->
                                        Just { start = low, length = high.counter - low.counter + 1 }

                                    _ ->
                                        Nothing

                            _ ->
                                Nothing
                    )

        deleted =
            List.concatMap
                (\op ->
                    case op.change of
                        Operation.Delete spans ->
                            spans

                        _ ->
                            []
                )
                operations

        open =
            openSpans mine doc
    in
    List.isEmpty others
        || (role == Commenter)
        && List.all fits others
        && (join inserted == join claimed)
        && List.all (\span -> List.any (holds span) open) (join deleted)


{-| Set an attribute on the characters of `fresh` alone, with marks that end on
them.
-}
exactly : String -> List Span -> { a | from : Int, to : Int, name : String, value : Maybe String } -> Text -> ( Text, List Operation )
exactly site fresh { from, to, name, value } doc =
    List.foldl
        (\{ start, length } ( current, done ) ->
            Text.mark site { from = Before start, to = After (advance (length - 1) start), name = name, value = value } current
                |> Tuple.mapSecond (\more -> done ++ more)
        )
        ( doc, [] )
        (Block.spans from (to - from) (Text.blocks doc) |> List.concatMap (\span -> List.filterMap (overlap span) fresh))


{-| Characters that suggestions of ours propose, deleted ones included.
-}
openSpans : (String -> Bool) -> Text -> List Span
openSpans mine doc =
    (read (Text.marks doc)).sites
        |> Dict.toList
        |> List.concatMap (\( site, segments ) -> List.map (Tuple.pair site) (Array.toList segments))
        |> List.filter (\( _, segment ) -> List.any (ownInsertion mine) (Dict.keys segment.values))
        |> List.map (\( site, segment ) -> { start = { counter = segment.low, site = site }, length = segment.high - segment.low + 1 })
        |> join


ownInsertion : (String -> Bool) -> String -> Bool
ownInsertion mine name =
    case kindOf name of
        Just ( Insertion, suggestion ) ->
            mine suggestion

        _ ->
            False


holds : Span -> Span -> Bool
holds inner outer =
    (inner.start.site == outer.start.site)
        && (inner.start.counter >= outer.start.counter)
        && (inner.start.counter + inner.length <= outer.start.counter + outer.length)


join : List Span -> List Span
join spans =
    let
        add span done =
            case done of
                last :: earlier ->
                    if last.start.site == span.start.site && span.start.counter <= last.start.counter + last.length then
                        { last | length = max last.length (span.start.counter + span.length - last.start.counter) } :: earlier

                    else
                        span :: done

                [] ->
                    [ span ]
    in
    List.sortBy (\span -> ( span.start.site, span.start.counter )) spans |> List.foldl add [] |> List.reverse


{-| The parts of `spans` that are still proposals of ours. Expects spans no
longer than one stretch of visible text.
-}
stillProposed : (String -> Bool) -> Text -> List Span -> List Span
stillProposed mine doc spans =
    let
        open =
            openSpans mine doc
    in
    List.concatMap (\span -> List.filterMap (overlap span) open) spans


{-| Change the marks where the suggestions in force differ from `wanted`.
Someone who may only suggest must claim every copy in `fresh`, so one without a
suggestion of its own gets a new one, and leaves the claims on other text alone.
-}
match : { a | site : String, strictly : Bool } -> { wanted : Board, fresh : List Span } -> Text -> ( Text, List Operation )
match { site, strictly } { wanted, fresh } doc =
    let
        drawing =
            Text.drawing doc

        has =
            read (Text.marks doc)

        ending =
            compare_ has.ending wanted.ending |> List.map (\( name, value ) -> { name = name, value = value, from = End, to = End })

        -- Cut wherever either answer changes.
        cells =
            List.concatMap
                (\part ->
                    cut (Dict.get part.start.site wanted.sites) { start = part.start, text = part.text, size = part.size, attributes = Dict.empty }
                        |> List.map (\inner -> { start = inner.start, size = inner.size, has = part.proposals, wants = inner.proposals })
                )
                (shown has drawing)

        isFresh start =
            List.any (holds { start = start, length = 1 }) fresh

        isClaim name _ =
            ownInsertion (always True) name

        claimed cell =
            if strictly && not (isFresh cell.start) then
                -- Ending a claim is accepting, and older text takes no new one.
                Dict.union (Dict.filter isClaim cell.has) (Dict.filter (\name value -> not (isClaim name value)) cell.wants)

            else if strictly && Dict.isEmpty (Dict.filter isClaim cell.wants) then
                Dict.insert (markName Insertion (newName site doc)) "0" cell.wants

            else
                cell.wants

        add ( name, value ) cell done =
            case Dict.get name done of
                Just (last :: earlier) ->
                    if advance last.size last.start == cell.start && last.value == value then
                        Dict.insert name ({ last | size = last.size + cell.size } :: earlier) done

                    else
                        Dict.insert name ({ start = cell.start, size = cell.size, value = value } :: last :: earlier) done

                _ ->
                    Dict.insert name [ { start = cell.start, size = cell.size, value = value } ] done

        changes =
            List.foldl (\cell done -> List.foldl (\each -> add each cell) done (compare_ cell.has (claimed cell))) Dict.empty cells
                |> Dict.toList
                |> List.concatMap
                    (\( name, stretches ) ->
                        List.map (\each -> { name = name, value = each.value, from = Before each.start, to = After (advance (each.size - 1) each.start) }) stretches
                    )
    in
    List.foldl
        (\each ( current, done ) -> Text.mark site each current |> Tuple.mapSecond (\more -> done ++ more))
        ( doc, [] )
        (changes ++ ending)


compare_ : Dict String String -> Dict String String -> List ( String, Maybe String )
compare_ has wants =
    Dict.merge
        (\name _ done -> ( name, Nothing ) :: done)
        (\name old new done ->
            if old == new then
                done

            else
                ( name, Just new ) :: done
        )
        (\name new done -> ( name, Just new ) :: done)
        has
        wants
        []
