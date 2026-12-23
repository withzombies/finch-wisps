module Main exposing (main)

{-| Which page is shown, and to whom. Everything else is in `SignIn`, `Home` and
`Meeting`.
-}

import Api exposing (Account, Problems, Room)
import Browser exposing (UrlRequest(..))
import Browser.Navigation as Nav
import Home
import Html exposing (Html, a, button, div, h1, header, main_, p, span, text)
import Html.Attributes exposing (class, href)
import Html.Events exposing (onClick)
import Json.Encode as Encode
import Meeting
import Ports
import SignIn
import Url exposing (Url)


type alias Model =
    { key : Nav.Key, origin : String, url : Url, account : Maybe Account, page : Page }


type Page
    = Loading
    | SigningIn SignIn.Model
    | AtHome Home.Model
    | InMeeting Meeting.Model
    | Missing
    | Unreachable String


type Msg
    = LinkPressed UrlRequest
    | UrlChanged Url
    | Recognised (Result Problems Account)
    | RoomFound String (Result Problems Room)
    | SignOutPressed
    | SignedOut (Result Problems ())
    | RetryPressed
    | ForSignIn SignIn.Msg
    | ForHome Home.Msg
    | ForMeeting Meeting.Msg


main : Program { origin : String } Model Msg
main =
    Browser.application
        { init = \flags url key -> ( { key = key, origin = flags.origin, url = url, account = Nothing, page = Loading }, Api.me Recognised )
        , view = view
        , update = update
        , subscriptions = \_ -> Sub.map ForMeeting Meeting.subscriptions
        , onUrlRequest = LinkPressed
        , onUrlChange = UrlChanged
        }


{-| The page of the address, for somebody who is signed in.
-}
open : Model -> ( Model, Cmd Msg )
open model =
    case String.split "/" model.url.path of
        [ "", "m", code ] ->
            ( { model | page = Loading }, Api.room code (RoomFound code) )

        _ ->
            let
                ( home, work ) =
                    Home.init
            in
            ( { model | page = AtHome home }, Cmd.map ForHome work )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( LinkPressed (Internal url), _ ) ->
            ( model, Nav.pushUrl model.key (Url.toString url) )

        ( LinkPressed (External url), _ ) ->
            ( model, Nav.load url )

        ( UrlChanged url, _ ) ->
            let
                ( next, work ) =
                    if model.account == Nothing then
                        ( { model | url = url }, Cmd.none )

                    else
                        open { model | url = url }
            in
            -- Going back also leaves a call, and turns off the camera.
            ( next, Cmd.batch [ Ports.command "leave" Encode.null, work ] )

        ( Recognised (Ok account), _ ) ->
            open { model | account = Just account }

        ( Recognised (Err problems), _ ) ->
            failed problems model

        ( RoomFound code answer, Loading ) ->
            -- Somebody may have gone elsewhere meanwhile, and must not find the camera on.
            if model.url.path /= "/m/" ++ code then
                ( model, Cmd.none )

            else
                case answer of
                    Ok room ->
                        Meeting.init model.origin room |> Tuple.mapBoth (\meeting -> { model | page = InMeeting meeting }) (Cmd.map ForMeeting)

                    Err problems ->
                        failed problems model

        ( RetryPressed, _ ) ->
            ( { model | page = Loading }, Api.me Recognised )

        ( SignOutPressed, _ ) ->
            ( model, Api.signOut SignedOut )

        ( SignedOut (Ok _), _ ) ->
            -- In the meantime somebody may have opened a room.
            ( { model | account = Nothing, page = SigningIn SignIn.init }, Ports.command "leave" Encode.null )

        ( SignedOut (Err problems), _ ) ->
            failed problems model

        ( ForSignIn news, SigningIn page ) ->
            let
                ( next, work, account ) =
                    SignIn.update news page
            in
            case account of
                Just _ ->
                    open { model | account = account }

                Nothing ->
                    ( { model | page = SigningIn next }, Cmd.map ForSignIn work )

        ( ForHome news, AtHome page ) ->
            let
                ( next, work ) =
                    Home.update model.key news page
            in
            case next.problems of
                Just problems ->
                    if problems.status == 401 then
                        failed problems model

                    else
                        ( { model | page = AtHome next }, Cmd.map ForHome work )

                Nothing ->
                    ( { model | page = AtHome next }, Cmd.map ForHome work )

        ( ForMeeting news, InMeeting page ) ->
            Meeting.update news page |> Tuple.mapBoth (\next -> { model | page = InMeeting next }) (Cmd.map ForMeeting)

        _ ->
            ( model, Cmd.none )


failed : Problems -> Model -> ( Model, Cmd Msg )
failed problems model =
    ( if problems.status == 401 then
        { model | account = Nothing, page = SigningIn SignIn.init }

      else if problems.status == 404 then
        { model | page = Missing }

      else
        { model | page = Unreachable problems.about }
    , Ports.command "leave" Encode.null
    )



-- What is shown


view : Model -> Browser.Document Msg
view model =
    case ( model.page, model.account ) of
        ( SigningIn page, _ ) ->
            { title = "Sign in – Roost", body = [ Html.map ForSignIn (SignIn.view page) ] }

        ( AtHome page, Just account ) ->
            { title = "Roost", body = [ viewHeader, Html.map ForHome (Home.view account page) ] }

        ( InMeeting page, _ ) ->
            { title = Meeting.title page, body = [ Html.map ForMeeting (Meeting.view page) ] }

        ( Missing, _ ) ->
            { title = "No such room – Roost", body = [ viewCard "There is no such room" "Check the link, or open a new room." (a [ class "primary", href "/" ] [ text "Home" ]) ] }

        ( Unreachable about, _ ) ->
            { title = "Roost", body = [ viewCard "Something went wrong" about (button [ class "primary", onClick RetryPressed ] [ text "Try again" ]) ] }

        _ ->
            { title = "Roost", body = [] }


viewHeader : Html Msg
viewHeader =
    header [ class "top" ] [ span [ class "title" ] [ text "Roost" ], button [ class "secondary", onClick SignOutPressed ] [ text "Sign out" ] ]


viewCard : String -> String -> Html msg -> Html msg
viewCard title about way =
    main_ [ class "card" ] [ h1 [] [ text title ], p [ class "quiet" ] [ text about ], div [ class "row" ] [ way ] ]
