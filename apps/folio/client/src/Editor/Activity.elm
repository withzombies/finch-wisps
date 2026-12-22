module Editor.Activity exposing (view)

{-| What has happened to the document, from the server's log.
-}

import Api exposing (Event, Problem)
import Editor.Days exposing (byDay, trouble)
import Html exposing (Html, div, li, p, span, text)
import Html.Attributes exposing (class)
import Json.Decode as Decode
import When exposing (Clock)


view : Clock -> { a | events : List Event, problem : Maybe Problem, loaded : Bool } -> Html msg
view clock model =
    let
        item event =
            li []
                [ span [ class "who" ] [ text event.person.display ]
                , text (" " ++ happened event)
                , span [ class "when" ] [ text (When.time clock event.at) ]
                , case said event of
                    Just words ->
                        p [ class "words" ] [ text words ]

                    Nothing ->
                        text ""
                ]
    in
    div []
        (trouble model "Nothing has happened yet." (List.isEmpty model.events)
            :: byDay clock .at item (List.reverse model.events)
        )


happened : Event -> String
happened event =
    case event.kind of
        "edited" ->
            "edited the text"

        "suggested" ->
            "suggested a change"

        "accepted" ->
            "accepted a suggestion"

        "rejected" ->
            "rejected a suggestion"

        "withdrawn" ->
            "withdrew a suggestion"

        "undone" ->
            "made changes after losing access, which were not kept"

        "commented" ->
            "commented"

        "resolved" ->
            "resolved a comment"

        "reopened" ->
            "reopened a comment"

        "named" ->
            if event.detail == "" then
                "removed the name of a version"

            else
                "named a version “" ++ event.detail ++ "”"

        "renamed" ->
            "renamed it to “" ++ event.detail ++ "”"

        "created" ->
            "created the document"

        "shared" ->
            "shared it with " ++ event.detail

        "unshared" ->
            "removed " ++ event.detail

        "link" ->
            case event.detail of
                "" ->
                    "closed the link"

                role ->
                    "let anyone with the link open it as " ++ role

        other ->
            other


{-| The words of a comment. The log holds the record as it was written.
-}
said : Event -> Maybe String
said event =
    if event.kind == "commented" then
        Decode.decodeString (Decode.field "text" Decode.string) event.detail |> Result.toMaybe

    else
        Nothing
