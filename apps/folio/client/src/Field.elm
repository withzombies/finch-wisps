module Field exposing (Field, about, plain, submit, trouble, view)

{-| The parts that forms are made of: a labelled input with a hint, the place
for a problem, and the button that sends the form.
-}

import Api exposing (Problem)
import Html exposing (Html, button, div, input, p, text)
import Html.Attributes exposing (attribute, class, disabled, for, id, required, type_, value)
import Html.Events exposing (onInput)


type alias Field =
    { name : String, label : String, hint : String, kind : String, complete : String }


{-| A field without a hint.
-}
plain : String -> String -> String -> String -> Field
plain name label kind complete =
    { name = name, label = label, hint = "", kind = kind, complete = complete }


{-| What is wrong with the field that the server calls `name`.
-}
about : String -> Maybe Problem -> Maybe String
about name problem =
    problem |> Maybe.andThen (\{ fields } -> List.filter (\( each, _ ) -> each == name) fields |> List.head |> Maybe.map Tuple.second)


{-| `complete` is what a browser may fill in. A field is required unless `more`
says otherwise.
-}
view : Field -> Maybe String -> String -> (String -> msg) -> List (Html.Attribute msg) -> Html msg
view { name, label, hint, kind, complete } wrong now typed more =
    div [ class "field" ]
        [ Html.label [ for name ] [ text label ]
        , input
            ([ id name
             , type_ kind
             , Html.Attributes.name name
             , attribute "autocomplete" complete
             , attribute "autocapitalize" "off"
             , attribute "aria-describedby" (name ++ "-problem " ++ name ++ "-hint")
             , attribute "aria-invalid"
                (if wrong == Nothing then
                    "false"

                 else
                    "true"
                )
             , required True
             , value now
             , onInput typed
             ]
                ++ more
            )
            []
        , p [ class "problem", id (name ++ "-problem"), attribute "role" "alert" ]
            [ text (Maybe.withDefault "" (Maybe.map (\message -> label ++ " " ++ message ++ ".") wrong)) ]
        , p [ class "hint", id (name ++ "-hint") ] [ text hint ]
        ]


{-| What no field of the form shows already. `shown` are the names the server has
for those fields.
-}
trouble : List String -> Maybe Problem -> Html msg
trouble shown problem =
    let
        isShown =
            List.any (\name -> about name problem /= Nothing) shown
    in
    p [ class "problem", attribute "role" "alert" ]
        [ text
            (if isShown then
                ""

             else
                Maybe.withDefault "" (Maybe.map .reason problem)
            )
        ]


submit : Bool -> String -> Html msg
submit busy label =
    button [ type_ "submit", class "primary wide", disabled busy ] [ text label ]
