module Text.Block exposing (Block, charBefore, edgeBefore, erase, fresh, holds, knows, offsetIn, place, positionOf, spans)

{-| The characters of a document, deleted ones included, as runs typed together.
Positions count visible Unicode scalars.
-}

import Operation exposing (CharId, Edge(..), Span, advance, isNewer)


type alias Block =
    { start : CharId, chars : List Char, size : Int, deleted : Bool }


charBefore : Int -> List Block -> Maybe CharId
charBefore position blocks =
    case blocks of
        [] ->
            Nothing

        block :: rest ->
            if position <= 0 then
                Nothing

            else if block.deleted then
                charBefore position rest

            else if position <= block.size then
                Just (advance (position - 1) block.start)

            else
                charBefore (position - block.size) rest


edgeBefore : Int -> List Block -> Edge
edgeBefore position blocks =
    case blocks of
        [] ->
            End

        block :: rest ->
            if block.deleted then
                edgeBefore position rest

            else if position < block.size then
                Before (advance position block.start)

            else
                edgeBefore (position - block.size) rest


spans : Int -> Int -> List Block -> List Span
spans from count blocks =
    case blocks of
        [] ->
            []

        block :: rest ->
            if count <= 0 then
                []

            else if block.deleted then
                spans from count rest

            else if from >= block.size then
                spans (from - block.size) count rest

            else
                let
                    length =
                        min count (block.size - from)
                in
                { start = advance from block.start, length = length } :: spans 0 (count - length) rest


knows : List Block -> Edge -> Bool
knows blocks edge =
    case edge of
        Before id ->
            holds blocks { start = id, length = 1 }

        After id ->
            holds blocks { start = id, length = 1 }

        End ->
            True


holds : List Block -> Span -> Bool
holds blocks span =
    let
        overlap block =
            if block.start.site /= span.start.site then
                0

            else
                max 0
                    (min (block.start.counter + block.size) (span.start.counter + span.length)
                        - max block.start.counter span.start.counter
                    )
    in
    List.sum (List.map overlap blocks) == span.length


fresh : CharId -> String -> Bool -> Block
fresh id content deleted =
    let
        chars =
            String.toList content
    in
    { start = id, chars = chars, size = List.length chars, deleted = deleted }


place : Block -> Maybe CharId -> List Block -> List Block
place block after blocks =
    case after of
        Nothing ->
            settleBlock block Nothing blocks

        Just parent ->
            placeAfter parent block [] blocks


placeAfter : CharId -> Block -> List Block -> List Block -> List Block
placeAfter parent block passed blocks =
    case blocks of
        [] ->
            List.reverse (block :: passed)

        first :: rest ->
            case offsetIn first parent of
                Nothing ->
                    placeAfter parent block (first :: passed) rest

                Just offset ->
                    let
                        ( left, right ) =
                            split (offset + 1) first
                    in
                    prepend passed (settleBlock block (Just left) (right ++ rest))


{-| Concurrent inserts at one spot sort newest first. Everything typed after a
newer neighbour is newer still, so whole blocks can be stepped over.
-}
settleBlock : Block -> Maybe Block -> List Block -> List Block
settleBlock block previous rest =
    let
        go passed blocks =
            case blocks of
                first :: others ->
                    if isNewer first.start block.start then
                        go (first :: passed) others

                    else
                        join passed blocks

                [] ->
                    join passed []

        join passed blocks =
            case passed of
                last :: earlier ->
                    if not last.deleted && not block.deleted && advance last.size last.start == block.start then
                        prepend earlier ({ last | chars = last.chars ++ block.chars, size = last.size + block.size } :: blocks)

                    else
                        prepend passed (block :: blocks)

                [] ->
                    block :: blocks
    in
    case previous of
        Just left ->
            go [ left ] rest

        Nothing ->
            go [] rest


prepend : List a -> List a -> List a
prepend reversed list =
    List.foldl (::) list reversed


offsetIn : Block -> CharId -> Maybe Int
offsetIn block id =
    let
        offset =
            id.counter - block.start.counter
    in
    if id.site == block.start.site && offset >= 0 && offset < block.size then
        Just offset

    else
        Nothing


split : Int -> Block -> ( Block, List Block )
split at block =
    if at >= block.size then
        ( block, [] )

    else
        ( { block | chars = List.take at block.chars, size = at }
        , [ { block | start = advance at block.start, chars = List.drop at block.chars, size = block.size - at } ]
        )


erase : Span -> Block -> List Block
erase span block =
    let
        low =
            max 0 (span.start.counter - block.start.counter)

        high =
            min block.size (span.start.counter + span.length - block.start.counter)

        piece from to deleted =
            if to > from then
                [ { start = advance from block.start
                  , chars = List.take (to - from) (List.drop from block.chars)
                  , size = to - from
                  , deleted = deleted
                  }
                ]

            else
                []
    in
    if block.deleted || block.start.site /= span.start.site || high <= low then
        [ block ]

    else
        piece 0 low False ++ piece low high True ++ piece high block.size False


{-| The visible position of an edge. One beside a deleted character is where
that character was.
-}
positionOf : Edge -> List Block -> Int
positionOf edge blocks =
    let
        find id extra seen rest =
            case rest of
                [] ->
                    seen

                block :: later ->
                    case offsetIn block id of
                        Just offset ->
                            if block.deleted then
                                seen

                            else
                                seen + offset + extra

                        Nothing ->
                            find id
                                extra
                                (if block.deleted then
                                    seen

                                 else
                                    seen + block.size
                                )
                                later
    in
    case edge of
        Before id ->
            find id 0 0 blocks

        After id ->
            find id 1 0 blocks

        End ->
            List.foldl
                (\block total ->
                    if block.deleted then
                        total

                    else
                        total + block.size
                )
                0
                blocks
