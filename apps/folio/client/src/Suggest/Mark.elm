module Suggest.Mark exposing (Author, Stretch, markAll, markOver, mine, ours)

{-| Marks that make a suggestion, and whose suggestion it is.
-}

import Access exposing (Person)
import Claims exposing (Kind, Shown, kindOf)
import Dict exposing (Dict)
import Operation exposing (CharId, Edge(..), Operation, advance)
import Protocol exposing (Identity)
import Text exposing (Text)


{-| `mine` says whether a suggestion is by the same person, from any tab.
-}
type alias Author =
    { site : String, mine : String -> Bool, now : Int }


{-| Whether a suggestion is by this person, from any of their tabs.
-}
mine : { a | identity : Maybe Identity, people : Dict String Person } -> String -> Bool
mine session suggestion =
    let
        person site =
            Dict.get site session.people |> Maybe.map .id

        site_ =
            Claims.suggester suggestion
    in
    case session.identity of
        Just { site } ->
            site == site_ || (person site /= Nothing && person site == person site_)

        Nothing ->
            False


{-| Our open suggestion of these kinds among some parts.
-}
ours : Author -> List Kind -> List Shown -> Maybe String
ours author kinds parts =
    parts
        |> List.concatMap (.proposals >> Dict.keys)
        |> List.filterMap kindOf
        |> List.filter (\( kind, suggestion ) -> List.member kind kinds && author.mine suggestion)
        |> List.head
        |> Maybe.map Tuple.second


type alias Stretch =
    { first : CharId, size : Int, value : Maybe String }


{-| One mark for each stretch, taking neighbours by id together.
-}
markAll : Author -> String -> Text -> List Stretch -> ( Text, List Operation )
markAll author name doc stretches =
    let
        add next done =
            case done of
                last :: earlier ->
                    if advance last.size last.first == next.first && last.value == next.value then
                        { last | size = last.size + next.size } :: earlier

                    else
                        next :: done

                [] ->
                    [ next ]

        set stretch ( current, operations ) =
            markOver author.site name stretch current |> Tuple.mapSecond (\more -> more :: operations)
    in
    List.foldl add [] stretches
        |> List.foldr set ( doc, [] )
        |> Tuple.mapSecond (List.reverse >> List.concat)


markOver : String -> String -> Stretch -> Text -> ( Text, List Operation )
markOver site name { first, size, value } =
    Text.mark site { from = Before first, to = After (advance (size - 1) first), name = name, value = value }
