module Editor.Mode exposing (Mode(..), bar, picker)

{-| Whether typing edits the text or suggests a change, and the two previews of
how the text would be. A preview is never the document, and says so.
-}

import Decide exposing (Verdict(..))
import Html exposing (Html, button, div, option, p, select, text)
import Html.Attributes exposing (attribute, class, id, selected, title, type_, value)
import Html.Events exposing (on, onClick, targetValue)
import Json.Decode as Decode


type Mode
    = Editing
    | Suggesting
    | Reading
    | Preview Verdict


label : Mode -> String
label mode =
    case mode of
        Editing ->
            "Editing"

        Suggesting ->
            "Suggesting"

        Reading ->
            "Reading"

        Preview Accepted ->
            "Preview: all accepted"

        Preview _ ->
            "Preview: none accepted"


{-| `choices` are what this person may do. Someone who may only suggest gets no
other way of typing.
-}
picker : List Mode -> Mode -> Html Mode
picker choices now =
    let
        all =
            choices ++ [ Preview Accepted, Preview Rejected ]

        find name =
            case List.filter (label >> (==) name) all of
                mode :: _ ->
                    Decode.succeed mode

                [] ->
                    Decode.fail "no such mode"
    in
    select
        [ id "mode"
        , class "tool-select mode"
        , attribute "aria-label" "Mode"
        , title "Edit, suggest changes, or see the text without suggestions"
        , on "change" (targetValue |> Decode.andThen find)
        ]
        (List.map (\mode -> option [ value (label mode), selected (mode == now) ] [ text (label mode) ]) all)


{-| Stands in for the toolbar during a preview.
-}
bar : Verdict -> msg -> Html msg
bar verdict back =
    div [ class "toolbar-row preview-bar", attribute "role" "region", attribute "aria-label" "Preview" ]
        [ p [ attribute "role" "status" ]
            [ text
                (if verdict == Accepted then
                    "Preview: how the text would be if every suggestion were accepted. Nothing has been accepted."

                 else
                    "Preview: the text without any suggestions. They are still open."
                )
            ]
        , button [ type_ "button", class "secondary", onClick back ] [ text "Back" ]
        ]
