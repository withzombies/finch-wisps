module Icon exposing (view)

{-| Line icons, 24 by 24, drawn in the text colour. They are decoration, so the button
around one always has a name of its own.
-}

import Html exposing (Html)
import Svg exposing (path, svg)
import Svg.Attributes exposing (class, d, viewBox)
import VirtualDom


view : String -> Html msg
view name =
    svg [ viewBox "0 0 24 24", class "icon", Svg.Attributes.fill "none", Svg.Attributes.stroke "currentColor", Svg.Attributes.strokeWidth "1.7", Svg.Attributes.strokeLinecap "round", Svg.Attributes.strokeLinejoin "round", VirtualDom.attribute "aria-hidden" "true" ] [ path [ d (shape name) ] [] ]


shape : String -> String
shape name =
    case name of
        "microphone" ->
            "M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3zM5 11a7 7 0 0 0 14 0M12 18v3"

        "microphone-off" ->
            "M9 9v2a3 3 0 0 0 5 2.2M15 10V6a3 3 0 0 0-5.8-1M5 11a7 7 0 0 0 11 5.7M19 11a7 7 0 0 1-.6 2.8M12 18v3M4 4l16 16"

        "camera" ->
            "M3 7h12v10H3zM15 11l6-3v8l-6-3"

        "camera-off" ->
            "M7 7h8v6M15 11l6-3v8M15 17H3V7M4 4l16 16"

        "hand" ->
            "M8 12V6a1.5 1.5 0 0 1 3 0v5M11 11V4.500a1.500 1.500 0 0 1 3 0V11M14 11V6a1.500 1.500 0 0 1 3 0v8a7 7 0 0 1-7 7c-3 0-4.500-2-6-5l-1-2.500a1.500 1.500 0 0 1 2.700-1.300L8 14"

        "chat" ->
            "M4 5h16v11H10l-5 4v-4H4z"

        "bitrates" ->
            "M4 20v-5M9.500 20V10M15 20v-7M20.500 20V4"

        "float" ->
            "M20 10V5H4v13h6M13 13h8v6h-8z"

        "leave" ->
            "M3 14c5-5 13-5 18 0l-2 3-4-1.500v-3a12 12 0 0 0-6 0v3L5 17z"

        "screen" ->
            "M3 5h18v11H3zM8 20h8M12 16v4M9 11l3-3 3 3M12 8v5"

        "more" ->
            "M12 5.500v.01M12 12v.01M12 18.500v.01"

        "copy" ->
            "M9 9h10v11H9zM5 15V4h10"

        "close" ->
            "M6 6l12 12M18 6 6 18"

        _ ->
            ""
