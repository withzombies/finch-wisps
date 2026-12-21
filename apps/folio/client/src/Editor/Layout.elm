module Editor.Layout exposing (Model, Msg(..), title, view)

{-| How the editor page is put together.
-}

import Api exposing (Problem)
import Browser.Navigation as Nav
import Comments
import Editor.Frame as Frame exposing (Panel(..))
import Editor.History as History
import Editor.Remarks as Remarks
import Editor.Sharing as Sharing
import Editor.Surface as Surface exposing (Mode(..))
import Editor.Toolbar as Toolbar
import Html exposing (Html, button, div, main_, p, text)
import Html.Attributes exposing (class, classList, id, type_)
import Html.Events exposing (onClick)
import Peers
import Ports exposing (Socket)
import Session exposing (Session)
import Text
import Undo
import When exposing (Clock)


type alias Model =
    { key : Nav.Key
    , id : String
    , address : String
    , mac : Bool
    , session : Session
    , toolbar : Toolbar.Model
    , panel : Maybe Panel
    , remarks : Remarks.Model
    , history : History.Model
    , sharing : Maybe Sharing.Model
    , createdAs : Maybe String
    , titleDraft : Maybe String
    , guarded : Bool
    , missing : Bool
    }


type Msg
    = Socket Socket
    | Probed (Result Problem Api.Sharing)
    | GotBeginnings (Result Problem (List Api.Event))
    | SurfaceSaid Surface.Event
    | ToolbarSaid Toolbar.Msg
    | RemarksSaid Remarks.Msg
    | HistorySaid History.Msg
    | SharingSaid Sharing.Msg
    | FrameSaid Frame.Msg
    | Focused


title : Model -> String
title model =
    case Text.entries "title" model.session.screen.doc |> List.filter (.key >> (==) "title") of
        entry :: _ ->
            entry.value

        [] ->
            Maybe.withDefault "Untitled" model.createdAs


view : Clock -> Model -> Html Msg
view clock model =
    if model.missing then
        Frame.missing

    else
        page clock model


page : Clock -> Model -> Html Msg
page clock model =
    let
        session =
            model.session

        threads =
            Comments.threads (Text.records session.screen.doc)

        editing =
            Session.canEdit session

        canComment =
            Session.canComment session

        chosen =
            History.previewing model.history

        shownThread =
            if model.panel == Just Remarks then
                model.remarks.active

            else
                Nothing

        frame =
            { document = model.id
            , title = Maybe.withDefault (title model) model.titleDraft
            , canRename = editing
            , status = session.status
            , started = session.identity /= Nothing
            , notice = session.notice
            , me = Peers.me session
            , others = Peers.others session
            , panel = model.panel
            , openComments = List.length (Comments.anchors threads)
            }

        mine site =
            Maybe.map .id (Peers.me session) == Just (Peers.personAt session site).id
    in
    div [ class "editor", classList [ ( "with-panel", model.panel /= Nothing ) ] ]
        [ Html.map FrameSaid (Frame.header frame)
        , case ( chosen, editing ) of
            ( Just revision, _ ) ->
                Html.map HistorySaid
                    (div [ class "toolbar-row preview-bar" ]
                        [ p [] [ text ("Version from " ++ When.ago clock revision.ended) ]
                        , button [ type_ "button", class "secondary", onClick History.Back ] [ text "Back" ]
                        , if editing then
                            button [ type_ "button", class "primary", onClick History.RestorePressed ] [ text "Restore this version" ]

                          else
                            text ""
                        ]
                    )

            ( Nothing, True ) ->
                div [ class "tools" ]
                    [ Html.map ToolbarSaid
                        (Toolbar.view
                            { look = Session.toolbar session
                            , canUndo = Undo.canUndo session.undo
                            , canRedo = Undo.canRedo session.undo
                            , mac = model.mac
                            }
                            model.toolbar
                        )
                    , Html.map FrameSaid Frame.commentButton
                    ]

            ( Nothing, False ) ->
                Html.map FrameSaid (Frame.limited canComment session)
        , main_ [ id "page", class "desk" ]
            [ div [ class "sheet", classList [ ( "away", chosen /= Nothing ) ] ]
                [ Html.map SurfaceSaid
                    (Surface.view
                        (if editing then
                            Editing

                         else if canComment then
                            Commenting

                         else
                            Reading
                        )
                        session
                    )
                , Surface.overlay { peers = Peers.peers session, threads = Comments.anchors threads, active = shownThread }
                ]
            , case ( chosen, model.history.preview ) of
                ( Just _, Just ( position, revision ) ) ->
                    div [ class "sheet preview" ] [ Surface.preview position revision ]

                ( Just _, Nothing ) ->
                    div [ class "sheet preview" ] [ p [ class "hint" ] [ text "Loading…" ] ]

                _ ->
                    text ""
            ]
        , case model.panel of
            Just Remarks ->
                Html.map RemarksSaid
                    (Remarks.view
                        { threads = threads
                        , places = Comments.places session.screen.drawing
                        , person = Peers.personAt session
                        , mine = mine
                        , canComment = canComment
                        , clock = clock
                        }
                        model.remarks
                    )
                    |> Frame.side FrameSaid Remarks

            Just History ->
                Html.map HistorySaid (History.view clock model.history) |> Frame.side FrameSaid History

            Just Activity ->
                History.activity clock model.history |> Frame.side FrameSaid Activity

            Nothing ->
                text ""
        , case model.sharing of
            Just sharing ->
                Html.map SharingSaid (Sharing.view sharing)

            Nothing ->
                text ""
        ]
