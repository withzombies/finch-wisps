module Editor.Wire exposing (apply, close, onDevice, onSocket, open, refused)

{-| Between an open document and everything beyond the page: the socket, and
what the browser keeps for when there is none.
-}

import Api exposing (Problem)
import Browser.Navigation as Nav
import Connection
import Device
import Editor.Layout exposing (Model, Msg(..))
import Editor.Leftover as Leftover
import Json.Decode as Decode
import Json.Encode as Encode
import Notice
import Ports exposing (Socket(..))
import Protocol
import Route
import Session exposing (Session, Status(..))
import Session.Stored as Stored
import Text


open : String -> Cmd Msg
open id =
    Cmd.batch [ Ports.openSocket (socketPath id), probe id ]


close : String -> Cmd msg
close id =
    Ports.closeSocket (socketPath id)


socketPath : String -> String
socketPath id =
    "/d/" ++ id ++ "/socket"


{-| Ask over HTTP why a socket would not open. A browser does not say.
-}
probe : String -> Cmd Msg
probe id =
    Api.sharing id Probed


onDevice : Device.Event -> Model -> Model
onDevice event model =
    case event of
        Device.Stored site seq ->
            { model | session = Stored.stored site seq model.session }

        Device.GotRecalled copy ->
            { model | session = Stored.recalled copy model.session, createdAs = Just copy.title }

        Device.Beginning operations ->
            { model | session = Connection.begun operations model.session }

        Device.Leftover found ->
            { model | leftover = Just (Leftover.from found) }

        _ ->
            model


{-| Take a new session, store what is new in it and send what it wants sent.
-}
apply : ( Session, List Protocol.ClientMessage ) -> Model -> ( Model, Cmd Msg )
apply ( session, messages ) model =
    let
        fresh =
            List.filter (\op -> op.seq > model.handed) session.unconfirmed
    in
    ( { model | session = session, handed = List.foldl (.seq >> max) model.handed fresh }
    , Cmd.batch
        ((case ( session.identity, fresh ) of
            ( Just identity, _ :: _ ) ->
                Device.keep identity fresh

            _ ->
                Cmd.none
         )
            :: List.map (Protocol.encodeClientMessage >> Encode.encode 0 >> Ports.send) messages
            ++ (case ( session.status, model.session.status ) of
                    ( Stopped _, Stopped _ ) ->
                        []

                    ( Stopped _, _ ) ->
                        [ close model.id ]

                    _ ->
                        []
               )
        )
    )


onSocket : Socket -> Model -> ( Model, Cmd Msg )
onSocket event model =
    case event of
        Opened ->
            apply (Connection.opened model.session) model

        Closed wasOpen ->
            ( { model | session = Connection.disconnected model.session }
            , if wasOpen then
                Cmd.none

              else
                probe model.id
            )

        Refused code reason ->
            let
                ( next, sending ) =
                    apply (Connection.refused code reason model.session) model
            in
            case ( model.session.identity, next.session.status ) of
                -- Edits given up because access changed or a suggestion was
                -- settled. The page goes on under another name.
                ( Just identity, Offline ) ->
                    ( { next | handed = 0 }, Cmd.batch [ sending, Device.dropSite identity.site ] )

                _ ->
                    ( next, sending )

        Message raw ->
            case Decode.decodeString Protocol.serverMessageDecoder raw of
                Ok message ->
                    let
                        ( next, cmd ) =
                            apply (Connection.received message model.session) model

                        untitled =
                            model.session.identity == Nothing && List.isEmpty (Text.entries "title" next.session.screen.doc)
                    in
                    ( next
                    , if untitled then
                        Cmd.batch [ cmd, Api.activity model.id GotBeginnings ]

                      else
                        cmd
                    )

                Err _ ->
                    apply (Connection.stop "the server sent something this page cannot read" model.session) model


refused : Problem -> Model -> ( Model, Cmd Msg )
refused problem model =
    if Api.isSignedOut problem then
        if Stored.unsent model.session then
            ( { model | session = Connection.signedOut model.session }, Cmd.none )

        else
            ( model, Nav.replaceUrl model.key (Route.login (Route.Document model.id)) )

    else if problem.status == 404 then
        if model.session.identity == Nothing then
            ( { model | missing = True }
            , Cmd.batch [ close model.id, Device.dropCopy model.id ]
            )

        else
            apply (Connection.stop "you no longer have access to this document" model.session) model

    else if problem.status == 503 then
        ( { model | session = Connection.unheard model.session }, Cmd.none )

    else
        ( model, Cmd.none )
