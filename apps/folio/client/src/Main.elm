port module Main exposing (main)

import Browser
import Html exposing (Html, div, h1, header, node, p, text)
import Html.Attributes exposing (attribute, property)
import Html.Events exposing (on)
import Json.Decode as Decode
import Json.Encode as Encode
import Protocol
import Session exposing (Session, Status(..))


port send : String -> Cmd msg


port connected : (() -> msg) -> Sub msg


port disconnected : (() -> msg) -> Sub msg


port received : (String -> msg) -> Sub msg


type alias Model =
    { name : String, session : Session }


type Msg
    = Connected
    | Disconnected
    | Received String
    | Typed Int String


main : Program String Model Msg
main =
    Browser.element
        { init = \name -> ( { name = name, session = Session.init }, Cmd.none )
        , update = update
        , subscriptions =
            \_ -> Sub.batch [ connected (\_ -> Connected), disconnected (\_ -> Disconnected), received Received ]
        , view = view
        }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( session, messages ) =
            step msg model.session
    in
    ( { model | session = session }
    , Cmd.batch (List.map (Protocol.encodeClientMessage >> Encode.encode 0 >> send) messages)
    )


step : Msg -> Session -> ( Session, List Protocol.ClientMessage )
step msg session =
    case msg of
        Connected ->
            Session.opened session

        Disconnected ->
            ( Session.disconnected session, [] )

        Received raw ->
            case Decode.decodeString Protocol.serverMessageDecoder raw of
                Ok message ->
                    Session.received message session

                Err _ ->
                    ( { session | status = Stopped "The server sent something this page cannot read." }, [] )

        Typed revision content ->
            Session.typed revision content session


view : Model -> Html Msg
view { name, session } =
    let
        content =
            Session.content session
    in
    div []
        [ header []
            [ h1 [] [ text name ]
            , p [ attribute "role" "status" ] [ text (describe session) ]
            ]
        , node "folio-editor"
            [ property "content"
                (Encode.object [ ( "revision", Encode.int content.revision ), ( "text", Encode.string content.text ) ])
            , property "enabled" (Encode.bool (canType session))
            , on "edit"
                (Decode.map2 Typed
                    (Decode.at [ "detail", "revision" ] Decode.int)
                    (Decode.at [ "detail", "text" ] Decode.string)
                )
            ]
            []
        ]


canType : Session -> Bool
canType session =
    case session.status of
        Stopped _ ->
            False

        _ ->
            session.identity /= Nothing


describe : Session -> String
describe session =
    case session.status of
        Connecting ->
            "Connecting…"

        Live ->
            "Connected"

        Offline ->
            if session.identity == Nothing then
                "Cannot reach the server. Retrying…"

            else
                "Offline. Your edits will be sent when you reconnect."

        Stopped reason ->
            "Editing stopped: " ++ reason ++ ". Copy anything you need, then reload."
