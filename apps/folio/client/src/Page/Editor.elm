module Page.Editor exposing (init, leave, subscriptions, unsaved, update)

{-| One open document: the text, and around it the title, the people here, the
toolbar and the side panels. This is what happens. Editor.Layout is how it
looks, and the editing itself is in Session.
-}

import Access exposing (Role(..))
import Api exposing (Problem)
import Browser.Dom
import Browser.Navigation as Nav
import Comments
import Device
import Editor.Frame as Frame exposing (Panel(..))
import Editor.History as History
import Editor.Layout exposing (Model, Msg(..), title)
import Editor.Leftover as Leftover
import Editor.Mode as Mode
import Editor.Proposals as Proposals
import Editor.Remarks as Remarks
import Editor.Sharing as Sharing
import Editor.Surface as Surface exposing (Event(..))
import Editor.Toolbar as Toolbar
import Editor.Wire as Wire exposing (apply)
import Notes
import Ports
import Rewind
import Route
import Screen
import Session
import Session.Stored as Stored
import Task
import Text
import When exposing (Clock)


init : { key : Nav.Key, origin : String, mac : Bool } -> String -> ( Model, Cmd Msg )
init { key, origin, mac } id =
    ( { key = key
      , id = id
      , address = origin ++ Route.toString (Route.Document id)
      , mac = mac
      , session = Session.init
      , toolbar = Toolbar.init
      , panel = Nothing
      , remarks = Remarks.init
      , lens = Nothing
      , history = History.init id
      , sharing = Nothing
      , createdAs = Nothing
      , titleDraft = Nothing
      , guarded = False
      , handed = 0
      , leftover = Nothing
      , missing = False
      }
    , Wire.open id
    )


{-| Called when the person goes to another page.
-}
leave : Model -> Cmd msg
leave model =
    Cmd.batch [ Wire.close model.id, Ports.guard False ]


unsaved : Model -> Bool
unsaved model =
    Stored.unsaved model.session


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.batch [ Ports.socket Socket, Device.events DeviceSaid ]


update : Clock -> Msg -> Model -> ( Model, Cmd Msg )
update clock msg before =
    let
        session =
            before.session

        model =
            { before | session = { session | now = clock.now } }

        ( next, cmd ) =
            step clock msg model
    in
    if unsaved next /= next.guarded then
        ( { next | guarded = unsaved next }, Cmd.batch [ cmd, Ports.guard (unsaved next) ] )

    else
        ( next, cmd )


step : Clock -> Msg -> Model -> ( Model, Cmd Msg )
step clock msg model =
    case msg of
        Socket event ->
            Wire.onSocket event model

        Probed (Ok _) ->
            ( model, Cmd.none )

        Probed (Err problem) ->
            Wire.refused problem model

        GotBeginnings (Ok events) ->
            ( { model
                | createdAs =
                    events
                        |> List.filter (\event -> event.kind == "created" && event.detail /= "")
                        |> List.head
                        |> Maybe.map .detail
              }
            , Cmd.none
            )

        GotBeginnings (Err _) ->
            ( model, Cmd.none )

        SurfaceSaid event ->
            onSurface clock.now event model

        ToolbarSaid Toolbar.Undo ->
            apply (Rewind.undo model.session) model

        ToolbarSaid Toolbar.Redo ->
            apply (Rewind.redo model.session) model

        ToolbarSaid inner ->
            let
                ( toolbar, cmd, action ) =
                    Toolbar.update inner (Session.toolbar model.session) model.toolbar

                ( next, sending ) =
                    case action of
                        Just wanted ->
                            apply (Session.perform 0 Nothing wanted model.session) model

                        Nothing ->
                            ( model, Cmd.none )
            in
            ( { next | toolbar = toolbar }, Cmd.batch [ sending, Cmd.map ToolbarSaid cmd ] )

        RemarksSaid inner ->
            let
                ( remarks, cmd, outcome ) =
                    Remarks.update clock.now inner model.remarks

                ( next, more ) =
                    case outcome of
                        Remarks.Change change ->
                            apply (Session.change change model.session) model

                        Remarks.Reveal thread ->
                            ( model, Ports.reveal thread )

                        Remarks.Finished ->
                            ( model, Ports.focusEditor )

                        Remarks.None ->
                            ( model, Cmd.none )
            in
            ( { next | remarks = remarks }, Cmd.batch [ Cmd.map RemarksSaid cmd, more ] )

        ProposalsSaid (Proposals.Settled verdict name) ->
            apply (Rewind.settle verdict name model.session) model

        ProposalsSaid (Proposals.Chose name) ->
            step clock (RemarksSaid (Remarks.Chose name)) model

        ProposalsSaid (Proposals.Said inner) ->
            step clock (RemarksSaid inner) model

        ModeChosen (Mode.Preview verdict) ->
            ( { model | lens = Just verdict }, Cmd.none )

        ModeChosen mode ->
            let
                session =
                    model.session
            in
            ( { model | lens = Nothing, session = { session | suggesting = mode == Mode.Suggesting } }, Ports.focusEditor )

        HistorySaid inner ->
            let
                ( history, cmd, outcome ) =
                    History.update inner model.history

                ( next, sending ) =
                    case outcome of
                        History.Restored version ->
                            apply (Rewind.restore version model.session) model

                        History.Change change ->
                            apply (Session.change change model.session) model

                        History.None ->
                            ( model, Cmd.none )
            in
            ( { next | history = history }
            , Cmd.batch
                [ Cmd.map HistorySaid cmd
                , sending
                , if inner == History.NamePressed then
                    focus "version-name"

                  else
                    Cmd.none
                ]
            )

        SharingSaid Sharing.Close ->
            ( { model | sharing = Nothing }, focus "share-button" )

        SharingSaid inner ->
            case model.sharing of
                Just open ->
                    let
                        ( sharing, cmd ) =
                            Sharing.update model.address inner open
                    in
                    ( { model | sharing = Just sharing }, Cmd.map SharingSaid cmd )

                Nothing ->
                    ( model, Cmd.none )

        FrameSaid inner ->
            onFrame inner model

        LeftoverSaid Leftover.Copied ->
            ( model, model.leftover |> Maybe.map (.words >> Ports.copy) |> Maybe.withDefault Cmd.none )

        LeftoverSaid Leftover.Discarded ->
            ( { model | leftover = Nothing }
            , if model.missing then
                Device.dropDocument model.id

              else
                Device.dropLeftovers model.id
            )

        DeviceSaid event ->
            ( Wire.onDevice event model, Cmd.none )

        Focused ->
            ( model, Cmd.none )


focus : String -> Cmd Msg
focus name =
    Task.attempt (\_ -> Focused) (Browser.Dom.focus name)


onSurface : Int -> Surface.Event -> Model -> ( Model, Cmd Msg )
onSurface now event model =
    case event of
        Did at revision range action ->
            apply (Session.perform at (Just ( revision, range )) action model.session) model

        Remarked revision given ->
            case Screen.at revision model.session.screen of
                Just shown ->
                    apply (Session.change (Comments.adopt now shown given) model.session) model

                Nothing ->
                    ( model, Cmd.none )

        Selected revision place ->
            apply (Session.selected revision place model.session) model

        Asked "undo" ->
            apply (Rewind.undo model.session) model

        Asked "redo" ->
            apply (Rewind.redo model.session) model

        Asked "link" ->
            let
                ( toolbar, cmd, _ ) =
                    Toolbar.update Toolbar.OpenLink (Session.toolbar model.session) model.toolbar
            in
            ( { model | toolbar = toolbar }, Cmd.map ToolbarSaid cmd )

        Asked "comment" ->
            startComment model

        Asked _ ->
            ( model, Cmd.none )

        Pressed thread ->
            ( { model | panel = Just Remarks, remarks = Remarks.open thread model.remarks }, focus ("thread-" ++ thread) )


startComment : Model -> ( Model, Cmd Msg )
startComment model =
    let
        shown =
            Screen.current model.session.screen
    in
    case ( Maybe.map Access.canComment model.session.role, Session.positions model.session ) of
        ( Just True, Just { anchor, head } ) ->
            if anchor == head then
                ( { model | panel = Just Remarks }, Cmd.none )

            else
                let
                    from =
                        min anchor head

                    to =
                        max anchor head

                    edges =
                        Comments.around from to shown

                    ( remarks, cmd ) =
                        Remarks.start edges.from edges.to (Notes.quote from to shown) model.remarks
                in
                ( { model | panel = Just Remarks, remarks = remarks }, Cmd.map RemarksSaid cmd )

        _ ->
            ( { model | panel = Just Remarks }, Cmd.none )


onFrame : Frame.Msg -> Model -> ( Model, Cmd Msg )
onFrame msg model =
    let
        history =
            model.history
    in
    case msg of
        Frame.Toggled panel ->
            let
                next =
                    if model.panel == Just panel then
                        Nothing

                    else
                        Just panel

                fresh =
                    History.init history.document
            in
            ( { model | panel = next, history = fresh }
            , case next of
                Just History ->
                    Cmd.map HistorySaid (History.load fresh)

                Just Activity ->
                    Cmd.map HistorySaid (History.loadActivity fresh)

                _ ->
                    Cmd.none
            )

        Frame.CommentPressed ->
            startComment model

        Frame.SharePressed ->
            let
                sharing =
                    Sharing.init model.id
            in
            ( { model | sharing = Just sharing }
            , Cmd.batch [ Cmd.map SharingSaid (Sharing.load sharing), Ports.showDialog "sharing" ]
            )

        Frame.TitleTyped words ->
            ( { model | titleDraft = Just words }, Cmd.none )

        Frame.TitleDone ->
            let
                name =
                    String.trim (Maybe.withDefault "" model.titleDraft)

                closed =
                    { model | titleDraft = Nothing }
            in
            if name == "" || name == title model then
                ( closed, Cmd.none )

            else
                apply (Session.change (\site -> Text.put site "title" (Just name)) model.session) closed

        Frame.TitleLeft ->
            ( { model | titleDraft = Nothing }, Ports.focusEditor )

        Frame.TitleEntered ->
            onFrame Frame.TitleDone model |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Ports.focusEditor ])

        Frame.ImportPressed ->
            ( model, Ports.chooseDocument )

        Frame.PrintPressed ->
            ( model, Ports.print )

        Frame.NoticeClosed ->
            ( { model | session = Session.quiet model.session }, Cmd.none )
