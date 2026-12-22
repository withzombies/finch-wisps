module Text.Loom exposing (Loom, blocks, from, isReady, note, weave)

{-| Applies many operations at once. Finding a character in a list of blocks
means walking the list, which is fine for a keystroke but not for a history of
100,000 edits. This holds the same document as a linked list of pieces with an
index, for each site, from character ids to pieces. It follows the rules in
Text.Block and must give the same document. crates/wisp\_crdt/src/loom.finch does
the same for the server.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Operation exposing (Change(..), CharId, Edge(..), Mark, Operation, Span, Version, advance, isNewer)
import Text.Block as Block exposing (Block)


{-| `next` is the piece that follows in the document, or -1.
-}
type alias Piece =
    { block : Block, next : Int }


{-| What one site inserted, in the order of its ids. Each insertion begins as one
piece and is cut into more by what others write or delete inside it.
-}
type alias Skein =
    Array { start : Int, size : Int, pieces : Array Int }


type alias Loom =
    { pieces : Array Piece, first : Int, skeins : Dict String Skein }


from : List Block -> Loom
from list =
    let
        last =
            List.length list - 1

        index position block =
            Dict.update block.start.site
                (Maybe.withDefault []
                    >> (::) { start = block.start.counter, size = block.size, pieces = Array.fromList [ position ] }
                    >> Just
                )
    in
    { pieces =
        List.indexedMap
            (\position block ->
                { block = block
                , next =
                    if position == last then
                        -1

                    else
                        position + 1
                }
            )
            list
            |> Array.fromList
    , first =
        if last < 0 then
            -1

        else
            0
    , skeins =
        List.indexedMap Tuple.pair list
            |> List.foldl (\( position, block ) -> index position block) Dict.empty
            |> Dict.map (\_ strands -> Array.fromList (List.sortBy .start strands))
    }


{-| Pieces that continue each other become one block.
-}
blocks : Loom -> List Block
blocks loom =
    let
        go next open done =
            case Array.get next loom.pieces of
                Just piece ->
                    case open of
                        Just run ->
                            if run.deleted == piece.block.deleted && advance run.size run.start == piece.block.start then
                                go piece.next (Just { run | size = run.size + piece.block.size, parts = piece.block.chars :: run.parts }) done

                            else
                                go piece.next (Just (begin piece.block)) (finish run :: done)

                        Nothing ->
                            go piece.next (Just (begin piece.block)) done

                Nothing ->
                    case open of
                        Just run ->
                            List.reverse (finish run :: done)

                        Nothing ->
                            List.reverse done

        begin block =
            { start = block.start, parts = [ block.chars ], size = block.size, deleted = block.deleted }

        finish run =
            { start = run.start
            , chars =
                case run.parts of
                    [ only ] ->
                        only

                    several ->
                        List.foldl (++) [] several
            , size = run.size
            , deleted = run.deleted
            }
    in
    go loom.first Nothing []


{-| Whether the text that a change builds on is here.
-}
isReady : Change -> Loom -> Bool
isReady change loom =
    case change of
        Insert _ Nothing _ ->
            True

        Insert _ (Just after) _ ->
            has after loom

        Delete targets ->
            List.all (\span -> holds span loom) targets

        SetMark mark ->
            knows mark.from loom && knows mark.to loom

        Put _ _ _ ->
            True


knows : Edge -> Loom -> Bool
knows edge loom =
    case edge of
        Before id ->
            has id loom

        After id ->
            has id loom

        End ->
            True


has : CharId -> Loom -> Bool
has id loom =
    strandOf id.counter (skeinOf id.site loom) /= Nothing


holds : Span -> Loom -> Bool
holds span loom =
    let
        skein =
            skeinOf span.start.site loom

        end =
            span.start.counter + span.length

        go counter =
            if counter >= end then
                True

            else
                case strandOf counter skein of
                    Just ( _, strand ) ->
                        go (strand.start + strand.size)

                    Nothing ->
                        False
    in
    span.length >= 0 && go span.start.counter


skeinOf : String -> Loom -> Skein
skeinOf site loom =
    Dict.get site loom.skeins |> Maybe.withDefault Array.empty


{-| The insertion that holds a character.
-}
strandOf : Int -> Skein -> Maybe ( Int, { start : Int, size : Int, pieces : Array Int } )
strandOf counter skein =
    let
        at =
            lastAtOrBelow counter (\index -> Array.get index skein |> Maybe.map .start) (Array.length skein)
    in
    case Array.get at skein of
        Just strand ->
            if counter - strand.start < strand.size then
                Just ( at, strand )

            else
                Nothing

        Nothing ->
            Nothing


{-| The last of `count` rising numbers that is not above `wanted`, or -1.
-}
lastAtOrBelow : Int -> (Int -> Maybe Int) -> Int -> Int
lastAtOrBelow wanted number count =
    let
        go low high =
            if high - low <= 1 then
                low

            else
                let
                    middle =
                        (low + high) // 2
                in
                if Maybe.withDefault wanted (number middle) <= wanted then
                    go middle high

                else
                    go low middle
    in
    go -1 count


{-| What a change does to the characters. It must be ready. Nothing when an id
comes after a higher one of the same site, which the index cannot hold.
-}
weave : Operation -> Loom -> Maybe Loom
weave op loom =
    case op.change of
        Insert id after content ->
            let
                block =
                    Block.fresh id content op.void

                skein =
                    skeinOf id.site loom

                isLater =
                    Array.get (Array.length skein - 1) skein
                        |> Maybe.map (\last -> id.counter >= last.start + last.size)
                        |> Maybe.withDefault True
            in
            if block.size == 0 then
                Just loom

            else if isLater then
                Just (place block after loom)

            else
                Nothing

        Delete targets ->
            if op.void then
                Just loom

            else
                Just (List.foldl erase loom targets)

        _ ->
            Just loom


place : Block -> Maybe CharId -> Loom -> Loom
place block after loom =
    let
        ( cutLoom, left ) =
            case after of
                Just id ->
                    cutAt (id.counter + 1) id loom

                Nothing ->
                    ( loom, -1 )

        nextOf index =
            Array.get index cutLoom.pieces |> Maybe.map .next |> Maybe.withDefault -1

        -- Concurrent inserts at one spot sort newest first.
        settle previous next =
            case Array.get next cutLoom.pieces of
                Just piece ->
                    if isNewer piece.block.start block.start then
                        settle next piece.next

                    else
                        ( previous, next )

                Nothing ->
                    ( previous, -1 )

        ( before, behind ) =
            settle left
                (if left < 0 then
                    cutLoom.first

                 else
                    nextOf left
                )

        index_ =
            Array.length cutLoom.pieces

        added =
            Array.push { block = block, next = behind } cutLoom.pieces
    in
    { pieces =
        if before < 0 then
            added

        else
            alter before (\piece -> { piece | next = index_ }) added
    , first =
        if before < 0 then
            index_

        else
            cutLoom.first
    , skeins =
        Dict.insert block.start.site
            (Array.push { start = block.start.counter, size = block.size, pieces = Array.fromList [ index_ ] } (skeinOf block.start.site cutLoom))
            cutLoom.skeins
    }


alter : Int -> (a -> a) -> Array a -> Array a
alter index update array =
    case Array.get index array of
        Just value ->
            Array.set index (update value) array

        Nothing ->
            array


{-| Make a piece end just before the character `counter`, unless one does. Gives
the piece that holds `id`.
-}
cutAt : Int -> CharId -> Loom -> ( Loom, Int )
cutAt counter id loom =
    let
        skein =
            skeinOf id.site loom

        startOf strand at =
            Array.get at strand.pieces |> Maybe.andThen (\index -> Array.get index loom.pieces) |> Maybe.map (.block >> .start >> .counter)
    in
    case strandOf id.counter skein of
        Just ( where_, strand ) ->
            let
                at =
                    lastAtOrBelow id.counter (startOf strand) (Array.length strand.pieces)

                index =
                    Array.get at strand.pieces |> Maybe.withDefault -1
            in
            case Array.get index loom.pieces of
                Just { block, next } ->
                    let
                        size =
                            counter - block.start.counter

                        added =
                            Array.length loom.pieces
                    in
                    if size <= 0 || size >= block.size then
                        ( loom, index )

                    else
                        ( { loom
                            | pieces =
                                loom.pieces
                                    |> Array.set index { block = { block | chars = List.take size block.chars, size = size }, next = added }
                                    |> Array.push
                                        { block = { block | start = advance size block.start, chars = List.drop size block.chars, size = block.size - size }
                                        , next = next
                                        }
                            , skeins =
                                Dict.insert id.site
                                    (Array.set where_
                                        { strand
                                            | pieces =
                                                Array.append (Array.push added (Array.slice 0 (at + 1) strand.pieces))
                                                    (Array.slice (at + 1) (Array.length strand.pieces) strand.pieces)
                                        }
                                        skein
                                    )
                                    loom.skeins
                          }
                        , index
                        )

                Nothing ->
                    ( loom, -1 )

        Nothing ->
            ( loom, -1 )


erase : Span -> Loom -> Loom
erase span loom =
    let
        end =
            span.start.counter + span.length

        go counter current =
            if counter >= end then
                current

            else
                let
                    id =
                        { counter = counter, site = span.start.site }

                    -- First what comes before it, then what comes after.
                    ( apart, _ ) =
                        cutAt counter id current

                    ( ready, index ) =
                        cutAt end id apart
                in
                case Array.get index ready.pieces of
                    Just { block } ->
                        go (block.start.counter + block.size)
                            { ready | pieces = alter index (\piece -> { piece | block = { block | deleted = True } }) ready.pieces }

                    Nothing ->
                        current
    in
    go span.start.counter loom


{-| What a change does to everything but the characters.
-}
note :
    Operation
    -> { a | version : Version, clock : Int, log : List Operation, marks : List Mark, records : Dict String { id : CharId, value : Maybe String } }
    -> { a | version : Version, clock : Int, log : List Operation, marks : List Mark, records : Dict String { id : CharId, value : Maybe String } }
note op doc =
    let
        next =
            { doc | version = Dict.insert op.site op.seq doc.version, log = op :: doc.log }

        isBeaten key id =
            Dict.get key doc.records |> Maybe.map (\current -> isNewer current.id id) |> Maybe.withDefault False
    in
    case op.change of
        Delete _ ->
            next

        Insert id _ content ->
            if content == "" then
                next

            else
                { next | clock = max doc.clock (id.counter + Operation.scalars content - 1) }

        SetMark mark ->
            { next
                | clock = max doc.clock mark.id.counter
                , marks =
                    if op.void then
                        doc.marks

                    else
                        mark :: doc.marks
            }

        Put id key value ->
            { next
                | clock = max doc.clock id.counter
                , records =
                    if op.void || isBeaten key id then
                        doc.records

                    else
                        Dict.insert key { id = id, value = value } doc.records
            }
