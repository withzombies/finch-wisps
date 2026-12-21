module Editor.Leftover exposing (Leftover, Msg(..), from, view)

{-| Edits from an earlier visit that the server would not take, shown so that
they can be copied.
-}

import Html exposing (Html, button, div, h2, p, section, text, textarea)
import Html.Attributes exposing (attribute, class, id, readonly, rows, type_, value)
import Html.Events exposing (onClick)
import Operation exposing (Change(..), Operation)
import Text


type alias Leftover =
    { reason : String, words : String, whole : Bool }


type Msg
    = Copied
    | Discarded


{-| The document with the edits in it, or only what they typed when the rest of
the document is not here to put them in.
-}
from : { reason : String, operations : List Operation, edits : List Operation } -> Leftover
from { reason, operations, edits } =
    let
        doc =
            Text.apply operations Text.empty

        typed op =
            case op.change of
                Insert _ _ words ->
                    words

                _ ->
                    ""

        whole =
            Text.pendingCount doc == 0
    in
    { reason = reason
    , words =
        if whole then
            Text.toString doc

        else
            String.concat (List.map typed edits)
    , whole = whole
    }


view : Leftover -> Html Msg
view leftover =
    section [ class "leftover", attribute "aria-labelledby" "leftover-title" ]
        [ h2 [ id "leftover-title" ] [ text "Some of your edits could not be saved" ]
        , p []
            [ text
                ((if leftover.reason == "" then
                    "The server did not accept them. "

                  else
                    "The server answered: " ++ leftover.reason ++ ". "
                 )
                    ++ (if leftover.whole then
                            "This is the document with your edits in it."

                        else
                            "This is what you typed."
                       )
                )
            ]
        , textarea [ readonly True, rows 8, value leftover.words, attribute "aria-label" "Your unsaved text" ] []
        , div [ class "row-end" ]
            [ button [ type_ "button", class "secondary", onClick Discarded ] [ text "Discard" ]
            , button [ type_ "button", class "primary", onClick Copied ] [ text "Copy text" ]
            ]
        ]
