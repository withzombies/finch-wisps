module Form exposing (checkbox, problem, text)

{-| A field with its label, and what is wrong with it below.
-}

import Html exposing (Html, div, input, label, p)
import Html.Attributes as Attr exposing (attribute, class, id, type_, value)
import Html.Events exposing (onCheck, onInput)


text : { id : String, label : String, kind : String, complete : String, hint : String, value : String, problem : Maybe String, onInput : String -> msg } -> Html msg
text field =
    div [ class "field" ]
        [ label [ Attr.for field.id ] [ Html.text field.label ]
        , input
            [ id field.id
            , type_ field.kind
            , value field.value
            , onInput field.onInput
            , attribute "autocomplete" field.complete
            , attribute "autocapitalize" "none"
            , attribute "aria-describedby" (field.id ++ "-hint " ++ field.id ++ "-problem")
            , attribute "aria-invalid"
                (if field.problem == Nothing then
                    "false"

                 else
                    "true"
                )
            ]
            []
        , p [ class "quiet", id (field.id ++ "-hint") ] [ Html.text field.hint ]
        , p [ class "problem", id (field.id ++ "-problem") ] [ Html.text (Maybe.withDefault "" field.problem) ]
        ]


checkbox : { id : String, label : String, isOn : Bool, onCheck : Bool -> msg } -> Html msg
checkbox field =
    div [ class "row" ]
        [ input [ id field.id, type_ "checkbox", Attr.checked field.isOn, onCheck field.onCheck ] []
        , label [ Attr.for field.id ] [ Html.text field.label ]
        ]


{-| Always there, so that screen readers notice when it fills.
-}
problem : String -> Html msg
problem what =
    p [ class "problem", attribute "role" "alert" ] [ Html.text what ]
