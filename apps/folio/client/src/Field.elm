module Field exposing (Field, plain, submit, trouble, view)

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


{-| `complete` is what a browser may fill in. A field is required unless `more`
says otherwise.
-}
view : Field -> String -> (String -> msg) -> List (Html.Attribute msg) -> Html msg
view { name, label, hint, kind, complete } now typed more =
    div [ class "field" ]
        [ Html.label [ for name ] [ text label ]
        , input
            ([ id name
             , type_ kind
             , Html.Attributes.name name
             , attribute "autocomplete" complete
             , attribute "autocapitalize" "off"
             , attribute "aria-describedby" (name ++ "-hint")
             , required True
             , value now
             , onInput typed
             ]
                ++ more
            )
            []
        , p [ class "hint", id (name ++ "-hint") ] [ text hint ]
        ]


trouble : Maybe Problem -> Html msg
trouble problem =
    p [ class "problem", attribute "role" "alert" ] [ text (Maybe.withDefault "" (Maybe.map .reason problem)) ]


submit : Bool -> String -> Html msg
submit busy label =
    button [ type_ "submit", class "primary wide", disabled busy ] [ text label ]
