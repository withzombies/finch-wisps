module Editor.Days exposing (byDay, trouble)

{-| Lists of things that happened, under a heading for each day.
-}

import Api exposing (Problem)
import Html exposing (Html, h3, li, ol, p, text)
import Html.Attributes exposing (attribute, class)
import When exposing (Clock)


{-| What to say when there is no list to show.
-}
trouble : { a | problem : Maybe Problem, loaded : Bool } -> String -> Bool -> Html msg
trouble model nothing empty =
    case model.problem of
        Just problem ->
            p [ class "problem", attribute "role" "alert" ] [ text problem.reason ]

        Nothing ->
            if not model.loaded then
                p [ class "hint" ] [ text "Loading…" ]

            else if empty then
                p [ class "hint" ] [ text nothing ]

            else
                text ""


{-| `list` is newest first.
-}
byDay : Clock -> (a -> Int) -> (a -> Html msg) -> List a -> List (Html msg)
byDay clock at item list =
    let
        add each groups =
            case groups of
                ( name, members ) :: rest ->
                    if name == When.day clock (at each) then
                        ( name, each :: members ) :: rest

                    else
                        ( When.day clock (at each), [ each ] ) :: groups

                [] ->
                    [ ( When.day clock (at each), [ each ] ) ]
    in
    List.foldl add [] list
        |> List.reverse
        |> List.concatMap (\( name, members ) -> [ h3 [] [ text name ], ol [ class "log" ] (List.reverse (List.map item members)) ])
