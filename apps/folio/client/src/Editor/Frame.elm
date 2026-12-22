module Editor.Frame exposing (Msg(..), Panel(..), commentButton, header, limited, missing, side)

{-| What surrounds the text: the title, who is here, and the panel buttons.
-}

import Access exposing (Person)
import Html exposing (Attribute, Html, a, aside, button, div, h1, h2, input, li, main_, p, span, text, ul)
import Html.Attributes exposing (attribute, class, classList, disabled, href, id, maxlength, title, type_, value)
import Html.Events exposing (on, onBlur, onClick, onInput)
import Icon
import Json.Decode as Decode
import Peers
import Route
import Session exposing (Session, Status(..))


type Panel
    = Remarks
    | History
    | Activity


type Msg
    = Toggled Panel
    | CommentPressed
    | SharePressed
    | TitleTyped String
    | TitleDone
    | TitleEntered
    | TitleLeft
    | PrintPressed
    | ImportPressed
    | NoticeClosed


type alias Frame =
    { document : String
    , title : String
    , canRename : Bool
    , canWrite : Bool
    , status : Status
    , started : Bool
    , kept : Bool
    , notice : Maybe String
    , me : Maybe Person
    , others : List Person
    , panel : Maybe Panel
    , openComments : Int
    , suggestions : Int
    }


header : Frame -> Html Msg
header frame =
    div [ class "top" ]
        [ Html.header []
            [ a [ href Route.home, class "tool", attribute "aria-label" "Your documents", title "Your documents" ] [ Icon.view "back" ]
            , div [ class "naming" ]
                [ if frame.canRename then
                    input
                        [ id "title"
                        , class "title"
                        , type_ "text"
                        , attribute "aria-label" "Title"
                        , maxlength 200
                        , value frame.title
                        , onInput TitleTyped
                        , onBlur TitleDone
                        , on "keydown" titleKeys
                        ]
                        []

                  else
                    h1 [ class "title" ] [ text frame.title ]
                , p [ class "status", classList [ ( "trouble", frame.status /= Live && frame.status /= Connecting ) ], attribute "role" "status" ]
                    [ text (describe frame) ]
                ]
            , presence frame
            , div [ class "panels" ]
                [ panelButton frame
                    Remarks
                    "comment"
                    (remarksLabel frame)
                    [ if frame.openComments + frame.suggestions == 0 then
                        text ""

                      else
                        span [ class "count", attribute "aria-hidden" "true" ] [ text (String.fromInt (frame.openComments + frame.suggestions)) ]
                    ]
                , panelButton frame History "history" "Version history" []
                , panelButton frame Activity "activity" "Activity" []
                , downloads frame
                , button [ type_ "button", id "share-button", class "primary", onClick SharePressed, disabled (not frame.started) ] [ text "Share" ]
                ]
            ]
        , case frame.notice of
            Just notice ->
                div [ class "notice", attribute "role" "alert" ]
                    [ p [] [ text notice ]
                    , button [ type_ "button", class "tool", attribute "aria-label" "Dismiss", onClick NoticeClosed ] [ Icon.view "close" ]
                    ]

            Nothing ->
                text ""
        ]


{-| The browser opens and closes this by itself, and saves what the links give.
-}
downloads : Frame -> Html Msg
downloads { document, canWrite } =
    let
        file ( format, words ) =
            a [ href ("/api/documents/" ++ document ++ "/export/" ++ format), attribute "download" "", class "menu-item" ] [ text words ]
    in
    div []
        [ button [ type_ "button", class "tool", attribute "popovertarget" "downloads", attribute "aria-label" "Download, print or import", title "Download, print or import" ] [ Icon.view "download" ]
        , div [ id "downloads", class "popover downloads", attribute "popover" "" ]
            (List.map file [ ( "docx", "Word document with comments" ), ( "docx?comments=no", "Word document without comments" ), ( "html", "Web page" ), ( "markdown", "Markdown" ), ( "text", "Plain text" ) ]
                ++ [ button [ type_ "button", class "menu-item", attribute "popovertarget" "downloads", onClick PrintPressed ] [ text "Print" ]
                   , p [ class "fine" ] [ text "Open suggestions are left out." ]
                   ]
                ++ (if canWrite then
                        [ button [ type_ "button", class "menu-item", attribute "popovertarget" "downloads", onClick ImportPressed ] [ text "Import a file…" ]
                        , p [ class "fine" ] [ text "Word, web page, Markdown or plain text. It goes in at the caret." ]
                        ]

                    else
                        []
                   )
            )
        ]


{-| Holds the number that the button shows, so that saying it works.
-}
remarksLabel : Frame -> String
remarksLabel frame =
    case ( frame.openComments, frame.suggestions ) of
        ( 0, 0 ) ->
            "Comments"

        ( open, 0 ) ->
            "Comments, " ++ String.fromInt open ++ " open"

        ( 0, suggested ) ->
            "Comments, " ++ String.fromInt suggested ++ " suggested"

        ( open, suggested ) ->
            "Comments, " ++ String.fromInt (open + suggested) ++ " in all, " ++ String.fromInt open ++ " open, " ++ String.fromInt suggested ++ " suggested"


titleKeys : Decode.Decoder Msg
titleKeys =
    Decode.field "key" Decode.string
        |> Decode.andThen
            (\key ->
                case key of
                    "Enter" ->
                        Decode.succeed TitleEntered

                    "Escape" ->
                        Decode.succeed TitleLeft

                    _ ->
                        Decode.fail "just typing"
            )


describe : Frame -> String
describe frame =
    case frame.status of
        Connecting ->
            "Connecting…"

        Live ->
            "Connected"

        Offline ->
            if frame.started && frame.kept then
                "Offline. Your edits are kept in this browser and sent when you reconnect."

            else if frame.started then
                "Offline. Keep this page open and your edits will be sent when you reconnect."

            else if frame.title /= "Untitled" then
                "Offline. You can read this copy, and edit once you reconnect."

            else
                "Cannot reach the server. Retrying…"

        Stopped reason ->
            "Editing stopped: " ++ reason ++ ". Copy anything you need, then reload."


presence : Frame -> Html Msg
presence frame =
    let
        everyone =
            List.map (\person -> ( person, person.display )) frame.others
                ++ (case ( frame.me, frame.status ) of
                        ( Just person, Live ) ->
                            [ ( person, person.display ++ " (you)" ) ]

                        _ ->
                            []
                   )

        face ( person, label ) =
            li [ class ("face peer-" ++ String.fromInt (Peers.colour person)), title label ]
                [ span [ attribute "aria-hidden" "true" ] [ text (Peers.initials person) ], span [ class "hidden" ] [ text label ] ]

        extra =
            List.length everyone - 5
    in
    ul [ class "faces", attribute "aria-label" "People here now" ]
        (List.map face (List.take 5 everyone)
            ++ (if extra > 0 then
                    [ li [ class "face more" ] [ text ("+" ++ String.fromInt extra) ] ]

                else
                    []
               )
        )


panelButton : Frame -> Panel -> String -> String -> List (Html Msg) -> Html Msg
panelButton frame panel icon label extra =
    button
        [ type_ "button"
        , class "tool"
        , id (panelId panel)
        , attribute "aria-label" label
        , title label
        , expanded (frame.panel == Just panel)
        , onClick (Toggled panel)
        ]
        (Icon.view icon :: extra)


expanded : Bool -> Attribute msg
expanded open =
    attribute "aria-expanded"
        (if open then
            "true"

         else
            "false"
        )


panelId : Panel -> String
panelId panel =
    case panel of
        Remarks ->
            "comments-button"

        History ->
            "history-button"

        Activity ->
            "activity-button"


panelTitle : Panel -> String
panelTitle panel =
    case panel of
        Remarks ->
            "Comments and suggestions"

        History ->
            "Version history"

        Activity ->
            "Activity"


commentButton : Html Msg
commentButton =
    button
        [ type_ "button"
        , class "secondary comment-button"
        , title "Comment on the selected text"
        , onClick CommentPressed
        ]
        [ Icon.view "comment", span [] [ text "Comment" ] ]


{-| Shown in place of the toolbar to someone who can only read.
-}
limited : Session -> Html Msg
limited session =
    div [ class "toolbar-row limited", attribute "role" "region", attribute "aria-label" "What you can do" ]
        (if session.identity == Nothing || isStopped session.status then
            [ p [] [ text "\u{00A0}" ] ]

         else
            [ p [] [ text "You can read this document." ] ]
        )


isStopped : Status -> Bool
isStopped status =
    case status of
        Stopped _ ->
            True

        _ ->
            False


{-| A panel beside the text.
-}
side : (Msg -> msg) -> Panel -> Html msg -> Html msg
side toMsg panel content =
    aside [ class "side", attribute "aria-labelledby" "side-title" ]
        [ Html.map toMsg
            (Html.header []
                [ h2 [ id "side-title" ] [ text (panelTitle panel) ]
                , button [ type_ "button", class "tool", attribute "aria-label" "Close panel", onClick (Toggled panel) ] [ Icon.view "close" ]
                ]
            )
        , content
        ]


missing : Html msg
missing =
    main_ [ class "message" ]
        [ h1 [] [ text "This document is not available" ]
        , p [] [ text "It may have been removed, or nobody has shared it with you. Ask the person who sent the link to add you." ]
        , a [ href Route.home, class "primary" ] [ text "Go to your documents" ]
        ]
