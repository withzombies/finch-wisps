module Text.Layers exposing (Layers, close, empty, every, limit, open, shown)

{-| The marks in force at one place, while a document is walked from start to
end. Matches crates/wisp\_crdt/src/layers.finch.

Marks named `comment:x` and `comment:y` are of one family, `comment:`. Any
number of a family may lie over the same text, so drawing them all could take
time that grows with their number squared. `shown` has only the newest few of
each family. `every` has them all, for commands that must not miss any.

-}

import Dict exposing (Dict)
import Operation exposing (Mark, isNewer)
import Set exposing (Set)


{-| How many marks of one family a character shows.
-}
limit : Int
limit =
    20


{-| Each list has the newest mark first. A mark may be open more than once, when
it also covers a copy.
-}
type alias Layers =
    { names : Dict String (List Mark), families : Dict String (List Mark), every : Dict String String }


empty : Layers
empty =
    { names = Dict.empty, families = Dict.empty, every = Dict.empty }


open : Mark -> Layers -> Layers
open mark =
    change (add mark) mark


close : Mark -> Layers -> Layers
close mark =
    change (remove mark) mark


change : (List Mark -> List Mark) -> Mark -> Layers -> Layers
change alter mark layers =
    let
        names =
            update alter mark.name layers.names
    in
    { names = names
    , families = update alter (family mark.name) layers.families
    , every =
        case Dict.get mark.name names |> Maybe.andThen List.head |> Maybe.andThen .value of
            Just value ->
                Dict.insert mark.name value layers.every

            Nothing ->
                Dict.remove mark.name layers.every
    }


update : (List Mark -> List Mark) -> String -> Dict String (List Mark) -> Dict String (List Mark)
update alter key stacks =
    case alter (Maybe.withDefault [] (Dict.get key stacks)) of
        [] ->
            Dict.remove key stacks

        stack ->
            Dict.insert key stack stacks


add : Mark -> List Mark -> List Mark
add mark stack =
    let
        ( newer, older ) =
            split mark stack []
    in
    List.foldl (::) (mark :: older) newer


remove : Mark -> List Mark -> List Mark
remove mark stack =
    let
        ( newer, older ) =
            split mark stack []
    in
    case older of
        first :: rest ->
            if first.id == mark.id then
                List.foldl (::) rest newer

            else
                stack

        [] ->
            stack


{-| The newer marks, nearest first, and the rest.
-}
split : Mark -> List Mark -> List Mark -> ( List Mark, List Mark )
split mark stack newer =
    case stack of
        first :: rest ->
            if isNewer first.id mark.id then
                split mark rest (first :: newer)

            else
                ( newer, stack )

        [] ->
            ( newer, [] )


family : String -> String
family name =
    case String.indexes ":" name of
        at :: _ ->
            String.left (at + 1) name

        [] ->
            name


every : Layers -> Dict String String
every =
    .every


shown : Layers -> Dict String String
shown layers =
    if Dict.size layers.every <= limit then
        layers.every

    else
        Dict.foldl (\_ stack found -> newest stack limit Set.empty found) Dict.empty layers.families


newest : List Mark -> Int -> Set String -> Dict String String -> Dict String String
newest stack left seen found =
    case stack of
        mark :: older ->
            if left == 0 then
                found

            else if Set.member mark.name seen then
                newest older left seen found

            else
                case mark.value of
                    Just value ->
                        newest older (left - 1) (Set.insert mark.name seen) (Dict.insert mark.name value found)

                    Nothing ->
                        newest older left (Set.insert mark.name seen) found

        [] ->
            found
