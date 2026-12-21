module Diff exposing (Splice, splices)

{-| The smallest practical set of replacements that turns one text into another.
It compares lines, then words within changed lines, then trims shared letters.
-}

import Array exposing (Array)
import Dict exposing (Dict)


{-| Replace `removed` characters at `position` of the old text. Positions count
Unicode scalars.
-}
type alias Splice =
    { position : Int, removed : Int, inserted : String }


{-| Differences in document order, all positioned in the old text. Apply the
last one first.
-}
splices : String -> String -> List Splice
splices before after =
    refine (lines before) (lines after) 0 (refine_ words trim)


lines : String -> List String
lines text =
    case List.reverse (String.split "\n" text) of
        last :: earlier ->
            List.foldl (\line done -> (line ++ "\n") :: done)
                (if last == "" then
                    []

                 else
                    [ last ]
                )
                earlier

        [] ->
            []


words : String -> List String
words text =
    let
        step char ( current, done ) =
            if char == ' ' || char == '\n' then
                ( [], String.fromChar char :: flush current done )

            else
                ( char :: current, done )

        flush current done =
            if List.isEmpty current then
                done

            else
                String.fromList (List.reverse current) :: done

        ( rest, found ) =
            String.foldl step ( [], [] ) text
    in
    List.reverse (flush rest found)


type alias Finer =
    Int -> String -> String -> List Splice


refine_ : (String -> List String) -> Finer -> Finer
refine_ tokens finer at before after =
    refine (tokens before) (tokens after) at finer


refine : List String -> List String -> Int -> Finer -> List Splice
refine before after at finer =
    let
        a =
            Array.fromList before

        b =
            Array.fromList after

        starts =
            List.foldl (\token ( sum, done ) -> ( sum + scalars token, Array.push sum done )) ( 0, Array.empty ) before
                |> (\( sum, done ) -> Array.push sum done)

        part from to tokens =
            String.concat (Array.toList (Array.slice from to tokens))
    in
    hunks a b
        |> List.concatMap
            (\hunk ->
                finer (at + Maybe.withDefault 0 (Array.get hunk.fromA starts))
                    (part hunk.fromA hunk.toA a)
                    (part hunk.fromB hunk.toB b)
            )


trim : Finer
trim at before after =
    let
        shared left right count =
            case ( left, right ) of
                ( x :: restX, y :: restY ) ->
                    if x == y then
                        shared restX restY (count + 1)

                    else
                        count

                _ ->
                    count

        a =
            String.toList before

        b =
            String.toList after

        start =
            shared a b 0

        end =
            shared (List.reverse (List.drop start a)) (List.reverse (List.drop start b)) 0

        removed =
            List.length a - start - end

        inserted =
            List.take (List.length b - start - end) (List.drop start b)
    in
    if removed == 0 && List.isEmpty inserted then
        []

    else
        [ { position = at + start, removed = removed, inserted = String.fromList inserted } ]


scalars : String -> Int
scalars =
    String.foldl (\_ total -> total + 1) 0



-- MYERS


type alias Hunk =
    { fromA : Int, toA : Int, fromB : Int, toB : Int }


{-| Past this many differences the texts have little in common, and a precise
answer would be slow and no more useful.
-}
limit : Int
limit =
    400


hunks : Array String -> Array String -> List Hunk
hunks a b =
    let
        sizeA =
            Array.length a

        sizeB =
            Array.length b

        slide x y =
            if x < sizeA && y < sizeB && Array.get x a == Array.get y b then
                slide (x + 1) (y + 1)

            else
                x

        reach k frontier =
            Maybe.withDefault -1 (Dict.get k frontier)

        entry d k frontier =
            if k == -d || (k /= d && reach (k - 1) frontier < reach (k + 1) frontier) then
                ( k + 1, reach (k + 1) frontier )

            else
                ( k - 1, reach (k - 1) frontier + 1 )

        walk d k frontier next =
            if k > d then
                Err next

            else
                let
                    ( _, x0 ) =
                        entry d k frontier

                    x =
                        slide x0 (x0 - k)
                in
                if x >= sizeA && x - k >= sizeB then
                    Ok ()

                else
                    walk d (k + 2) frontier (Dict.insert k x next)

        search d frontier trace =
            if d > limit then
                [ { fromA = 0, toA = sizeA, fromB = 0, toB = sizeB } ]

            else
                case walk d -d frontier frontier of
                    Ok () ->
                        back d (sizeA - sizeB) (frontier :: trace) []

                    Err next ->
                        search (d + 1) next (frontier :: trace)

        -- Each earlier frontier says which single insertion or deletion came
        -- before the final slide along a diagonal.
        back d k trace done =
            case trace of
                frontier :: earlier ->
                    if d == 0 then
                        done

                    else
                        let
                            ( previous, x0 ) =
                                entry d k frontier

                            fromX =
                                reach previous frontier
                        in
                        back (d - 1)
                            previous
                            earlier
                            (join { fromA = fromX, toA = x0, fromB = fromX - previous, toB = x0 - k } done)

                [] ->
                    done
    in
    search 0 (Dict.singleton 1 0) []


join : Hunk -> List Hunk -> List Hunk
join hunk done =
    case done of
        next :: later ->
            if hunk.toA == next.fromA && hunk.toB == next.fromB then
                { hunk | toA = next.toA, toB = next.toB } :: later

            else
                hunk :: done

        [] ->
            [ hunk ]
