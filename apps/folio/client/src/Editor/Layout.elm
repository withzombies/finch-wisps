module Editor.Layout exposing (Model, Msg(..), title, view)

{-| How the editor page is put together.
-}

import Api exposing (Problem)
import Browser.Navigation as Nav
import Comments
import Device
import Editor.Activity as Activity
import Editor.Frame as Frame exposing (Panel(..))
import Editor.History as History
import Editor.Leftover as Leftover exposing (Leftover)
import Editor.Remarks as Remarks
import Editor.Sharing as Sharing
import Editor.Surface as Surface exposing (Mode(..))
import Editor.Toolbar as Toolbar
import Html exposing (Html, div, main_, text)
import Html.Attributes exposing (attribute, class, classList, id)
import Past
import Peers
import Ports exposing (Socket)
import Session exposing (Session)
import Session.Stored as Stored
import Text
import Undo
import When exposing (Clock)


{-| `handed` is the number of our latest edit given to the browser to store.
-}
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
    , handed : Int
    , leftover : Maybe Leftover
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
    | LeftoverSaid Leftover.Msg
    | DeviceSaid Device.Event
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
        div [] [ leftovers model, Frame.missing ]

    else
        page clock model


leftovers : Model -> Html Msg
leftovers model =
    model.leftover
        |> Maybe.map (Leftover.view >> Html.map LeftoverSaid)
        |> Maybe.withDefault (text "")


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
            { title = Maybe.withDefault (title model) model.titleDraft
            , canRename = editing
            , status = session.status
            , started = session.identity /= Nothing
            , kept = not (Stored.unsaved session)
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
            ( True, _ ) ->
                Html.map HistorySaid (History.bar clock editing model.history)

            ( False, True ) ->
                div [ class "tools", attribute "role" "region", attribute "aria-label" "Tools" ]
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

            ( False, False ) ->
                Html.map FrameSaid (Frame.limited canComment session)
        , main_ [ id "page", class "desk" ]
            [ leftovers model
            , div [ class "sheet", classList [ ( "away", chosen ) ] ]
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
            , Html.map HistorySaid (History.preview model.history)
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
                Html.map HistorySaid (History.view clock (Past.named (Text.records session.screen.doc)) model.history) |> Frame.side FrameSaid History

            Just Activity ->
                Activity.view clock model.history |> Frame.side FrameSaid Activity

            Nothing ->
                text ""
        , case model.sharing of
            Just sharing ->
                Html.map SharingSaid (Sharing.view sharing)

            Nothing ->
                text ""
        ]
