module Editor.Swatches exposing (view)

{-| The menu of colours for text or for its background.
-}

import Html exposing (Html, button, div, span, text)
import Html.Attributes exposing (attribute, class, id, type_)
import Html.Events exposing (onClick)
import Style


view : Html.Attribute msg -> (Maybe String -> msg) -> String -> Maybe String -> Html msg
view onEscape choose name now =
    let
        swatch colour shown =
            button
                [ type_ "button"
                , id ("swatch-" ++ name ++ "-" ++ Maybe.withDefault "none" colour)
                , class ("swatch " ++ name ++ "-" ++ Maybe.withDefault "none" colour)
                , attribute "aria-pressed"
                    (if colour == now then
                        "true"

                     else
                        "false"
                    )
                , onClick (choose colour)
                ]
                [ span [ class "swatch-sample", attribute "aria-hidden" "true" ] [ text "A" ], text shown ]
    in
    div [ class "popover", onEscape ]
        (swatch Nothing "None"
            :: List.map (\each -> swatch (Just each) (colourName each)) Style.colours
        )


colourName : String -> String
colourName value =
    if value == "gray" then
        "Grey"

    else
        String.toUpper (String.left 1 value) ++ String.dropLeft 1 value
