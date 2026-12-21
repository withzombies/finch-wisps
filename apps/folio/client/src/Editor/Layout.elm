module Editor.Layout exposing (Model, Msg(..), title, view)

{-| How the editor page is put together.
-}

import Api exposing (Problem)
import Browser.Navigation as Nav
import Comments
import Decide exposing (Verdict)
import Dict
import Editor.Frame as Frame exposing (Panel(..))
import Editor.History as History
import Editor.Mode as Mode
import Editor.Proposals as Proposals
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
import Suggestions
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
    , lens : Maybe Verdict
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
    | ProposalsSaid Proposals.Msg
    | ModeChosen Mode.Mode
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

        suggestions =
            Suggestions.list session.screen.drawing session.screen.doc

        editing =
            Session.canEdit session

        context =
            { threads = threads
            , places = Comments.places session.screen.drawing
            , person = Peers.personAt session
            , mine = mine
            , canComment = canComment
            , clock = clock
            }

        lens =
            if chosen == Nothing then
                model.lens

            else
                Nothing

        modes =
            if editing then
                [ Mode.Editing, Mode.Suggesting ]

            else if canComment then
                [ Mode.Suggesting ]

            else
                [ Mode.Reading ]

        mode =
            if not canComment then
                Mode.Reading

            else if Session.suggests session then
                Mode.Suggesting

            else
                Mode.Editing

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
            , suggestions = List.length suggestions
            }

        suggesters =
            suggestions |> List.map (\each -> ( each.site, Peers.personAt session each.site )) |> Dict.fromList

        mine site =
            Maybe.map .id (Peers.me session) == Just (Peers.personAt session site).id
    in
    div [ class "editor", classList [ ( "with-panel", model.panel /= Nothing ) ] ]
        [ Html.map FrameSaid (Frame.header frame)
        , case ( chosen, lens, canComment ) of
            ( Just revision, _, _ ) ->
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

            ( Nothing, Just verdict, _ ) ->
                Mode.bar verdict (ModeChosen mode)

            ( Nothing, Nothing, True ) ->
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
                    , Html.map ModeChosen (Mode.picker modes mode)
                    , Html.map FrameSaid Frame.commentButton
                    ]

            ( Nothing, Nothing, False ) ->
                div [ class "tools" ]
                    [ Html.map FrameSaid (Frame.limited session)
                    , if List.isEmpty suggestions then
                        text ""

                      else
                        Html.map ModeChosen (Mode.picker modes mode)
                    ]
        , main_ [ id "page", class "desk" ]
            [ div [ class "sheet", classList [ ( "away", chosen /= Nothing || lens /= Nothing ) ] ]
                [ Html.map SurfaceSaid
                    (Surface.view
                        (case mode of
                            Mode.Editing ->
                                Editing

                            Mode.Suggesting ->
                                Suggesting

                            _ ->
                                Reading
                        )
                        session
                    )
                , Surface.overlay { peers = Peers.peers session, threads = Comments.anchors threads, active = shownThread, suggesters = suggesters }
                ]
            , case ( chosen, model.history.preview ) of
                ( Just _, Just ( position, revision ) ) ->
                    div [ class "sheet preview" ] [ Surface.preview position revision ]

                ( Just _, Nothing ) ->
                    div [ class "sheet preview" ] [ p [ class "hint" ] [ text "Loading…" ] ]

                _ ->
                    case lens of
                        Just verdict ->
                            div [ class "sheet preview" ] [ Surface.settled session.screen.gone (Decide.preview verdict session.screen.doc) ]

                        Nothing ->
                            text ""
            ]
        , case model.panel of
            Just Remarks ->
                div []
                    [ Html.map ProposalsSaid (Proposals.view { suggestions = suggestions, canDecide = editing } context model.remarks)
                    , Html.map RemarksSaid (Remarks.view context model.remarks)
                    ]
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
