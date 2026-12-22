module Icon exposing (view)

{-| Line icons, 20 by 20, drawn in the text colour. They are decoration, so the
button around one always has a name of its own.
-}

import Html exposing (Html)
import Svg exposing (path, svg)
import Svg.Attributes exposing (class, d, fill, stroke, strokeLinecap, strokeLinejoin, strokeWidth, viewBox)
import VirtualDom


view : String -> Html msg
view name =
    svg
        [ viewBox "0 0 20 20"
        , class "icon"
        , fill "none"
        , stroke "currentColor"
        , strokeWidth "1.6"
        , strokeLinecap "round"
        , strokeLinejoin "round"
        , VirtualDom.attribute "aria-hidden" "true"
        ]
        [ path [ d (shape name) ] [] ]


shape : String -> String
shape name =
    case name of
        "bold" ->
            "M6 4h5a3 3 0 0 1 0 6H6zM6 10h6a3 3 0 0 1 0 6H6z"

        "italic" ->
            "M9 4h6M5 16h6M12 4 8 16"

        "underline" ->
            "M6 3v6a4 4 0 0 0 8 0V3M5 17h10"

        "strike" ->
            "M3 10h14M14 6c-.5-1.500-2-2.500-4-2.500-2.300 0-4 1.200-4 3 0 1.500 1 2.500 3 3M6 14c.5 1.500 2 2.500 4 2.500 2.300 0 4-1.200 4-3 0-.500-.100-1-.400-1.500"

        "code" ->
            "M7 6 3 10l4 4M13 6l4 4-4 4"

        "link" ->
            "M8.500 11.500a3 3 0 0 0 4.200 0l2.800-2.800a3 3 0 0 0-4.200-4.200l-1 1M11.500 8.500a3 3 0 0 0-4.200 0l-2.800 2.800a3 3 0 0 0 4.200 4.200l1-1"

        "bullet" ->
            "M8 5h9M8 10h9M8 15h9M3.500 5h.01M3.500 10h.01M3.500 15h.01"

        "number" ->
            "M8 5h9M8 10h9M8 15h9M2.500 4 3.700 3.200V7M2.500 13.200c.300-1.200 2.200-1 2 .200-.100.700-1.300 1.300-2 2.400h2.200"

        "outdent" ->
            "M3 4h14M10 8h7M10 12h7M3 16h14M6 8l-3 2 3 2"

        "indent" ->
            "M3 4h14M10 8h7M10 12h7M3 16h14M3 8l3 2-3 2"

        "left" ->
            "M3 4h14M3 8h9M3 12h14M3 16h9"

        "center" ->
            "M3 4h14M6 8h8M3 12h14M6 16h8"

        "right" ->
            "M3 4h14M8 8h9M3 12h14M8 16h9"

        "justify" ->
            "M3 4h14M3 8h14M3 12h14M3 16h14"

        "undo" ->
            "M7 4 3 8l4 4M3 8h9a4.500 4.500 0 0 1 0 9H9"

        "redo" ->
            "M13 4l4 4-4 4M17 8H8a4.500 4.500 0 0 0 0 9h3"

        "comment" ->
            "M3 5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H9l-4 3v-3a2 2 0 0 1-2-2z"

        "history" ->
            "M3.500 10a6.500 6.500 0 1 0 2-4.700L3.500 7.200M3.500 3.500v3.700h3.700M10 6.500V10l2.500 1.500"

        "steps" ->
            "M4 5h12M7 10h9M7 15h9"

        "activity" ->
            "M2.500 10H6l2.500-6 3 12L14 10h3.500"

        "close" ->
            "M5 5l10 10M15 5 5 15"

        "check" ->
            "M4 10.500 8 14.500 16 5.500"

        "plus" ->
            "M10 4v12M4 10h12"

        "color" ->
            "M5 13 10 3l5 10M6.700 9.700h6.600"

        "highlight" ->
            "M12 3l5 5-7 7H5v-5zM9.500 5.500l5 5"

        "image" ->
            "M3 4h14v12H3zM3 13.500l4-4 3.500 3.500 2-2 4.500 4M12.500 7.500h.01"

        "note" ->
            "M3 6h7M3 10h9M3 14h11M14 3.500l1.500-1v5M14 7.500h3"

        "table" ->
            "M3 4h14v12H3zM3 8h14M3 12h14M8 4v12M12.500 4v12"

        "download" ->
            "M10 3v9M6.500 8.500 10 12l3.500-3.500M4 15.500h12"

        "back" ->
            "M12 4l-6 6 6 6"

        _ ->
            ""
