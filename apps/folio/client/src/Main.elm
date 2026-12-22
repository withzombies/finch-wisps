module Main exposing (main)

{-| Folio in the browser. This picks the page for the address.
-}

import Browser exposing (UrlRequest(..))
import Browser.Navigation as Nav
import Editor.Frame as Frame
import Editor.Layout as Layout
import Html
import Page.Account as Account
import Page.Confirm as Confirm
import Page.Documents as Documents
import Page.Editor as Editor
import Page.Invitation as Invitation
import Page.Login as Login
import Page.Recover as Recover
import Route exposing (Route(..))
import Task
import Time
import Url exposing (Url)
import When exposing (Clock)


type alias Flags =
    { now : Int, mac : Bool }


type alias Model =
    { key : Nav.Key, url : Url, mac : Bool, clock : Clock, page : Page }


type Page
    = LoginPage Login.Model
    | DocumentsPage Documents.Model
    | EditorPage Layout.Model
    | AccountPage Account.Model
    | RecoverPage Recover.Model
    | ConfirmPage Confirm.Model
    | InvitationPage Invitation.Model
    | MissingPage


type Msg
    = LinkPressed UrlRequest
    | UrlChanged Url
    | Tick Time.Posix
    | GotZone Time.Zone
    | LoginSaid Login.Msg
    | DocumentsSaid Documents.Msg
    | EditorSaid Layout.Msg
    | AccountSaid Account.Msg
    | RecoverSaid Recover.Msg
    | ConfirmSaid Confirm.Msg
    | InvitationSaid Invitation.Msg


main : Program Flags Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , subscriptions = subscriptions
        , view = view
        , onUrlRequest = LinkPressed
        , onUrlChange = UrlChanged
        }


init : Flags -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        ( model, cmd ) =
            open { key = key, url = url, mac = flags.mac, clock = When.clock flags.now, page = MissingPage }
    in
    ( model, Cmd.batch [ cmd, Task.perform GotZone Time.here ] )


{-| Start the page that the address names.
-}
open : Model -> ( Model, Cmd Msg )
open model =
    case Route.fromUrl model.url of
        Login next ->
            ( { model | page = LoginPage (Login.init model.key next) }, Cmd.none )

        Documents ->
            let
                ( page, cmd ) =
                    Documents.init model.key
            in
            ( { model | page = DocumentsPage page }, Cmd.map DocumentsSaid cmd )

        Document id ->
            let
                url =
                    model.url

                ( page, cmd ) =
                    Editor.init
                        { key = model.key
                        , origin = Url.toString { url | path = "", query = Nothing, fragment = Nothing }
                        , mac = model.mac
                        }
                        id
            in
            ( { model | page = EditorPage page }, Cmd.map EditorSaid cmd )

        Route.Account ->
            Account.init model.key |> on model AccountPage AccountSaid

        Forgot ->
            ( { model | page = RecoverPage Recover.forgot }, Cmd.none )

        Reset token ->
            ( { model | page = RecoverPage (Recover.choose token) }, Cmd.none )

        Route.Confirm token ->
            ( { model | page = ConfirmPage (Confirm.init token) }, Cmd.none )

        Invite token ->
            Invitation.init model.key token |> on model InvitationPage InvitationSaid

        Missing ->
            ( { model | page = MissingPage }, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( LinkPressed (Internal url), page ) ->
            ( model
            , if holdsWork page then
                -- A full load, so the browser asks before work is lost.
                Nav.load (Url.toString url)

              else
                Nav.pushUrl model.key (Url.toString url)
            )

        ( LinkPressed (External address), _ ) ->
            ( model, Nav.load address )

        ( UrlChanged url, page ) ->
            if Route.fromUrl url == Route.fromUrl model.url then
                ( { model | url = url }, Cmd.none )

            else
                let
                    ( next, cmd ) =
                        open { model | url = url }
                in
                ( next
                , case page of
                    EditorPage left ->
                        Cmd.batch [ Editor.leave left, cmd ]

                    _ ->
                        cmd
                )

        ( Tick now, _ ) ->
            let
                clock =
                    model.clock
            in
            ( { model | clock = { clock | now = Time.posixToMillis now } }, Cmd.none )

        ( GotZone zone, _ ) ->
            let
                clock =
                    model.clock
            in
            ( { model | clock = { clock | zone = zone } }, Cmd.none )

        ( LoginSaid inner, LoginPage page ) ->
            Login.update inner page |> on model LoginPage LoginSaid

        ( DocumentsSaid inner, DocumentsPage page ) ->
            Documents.update inner page |> on model DocumentsPage DocumentsSaid

        ( EditorSaid inner, EditorPage page ) ->
            Editor.update model.clock inner page |> on model EditorPage EditorSaid

        ( AccountSaid inner, AccountPage page ) ->
            Account.update inner page |> on model AccountPage AccountSaid

        ( RecoverSaid inner, RecoverPage page ) ->
            Recover.update inner page |> on model RecoverPage RecoverSaid

        ( ConfirmSaid inner, ConfirmPage page ) ->
            Confirm.update inner page |> on model ConfirmPage ConfirmSaid

        ( InvitationSaid inner, InvitationPage page ) ->
            Invitation.update inner page |> on model InvitationPage InvitationSaid

        _ ->
            -- An answer for a page that has been left.
            ( model, Cmd.none )


on : Model -> (page -> Page) -> (msg -> Msg) -> ( page, Cmd msg ) -> ( Model, Cmd Msg )
on model toPage toMsg ( page, cmd ) =
    ( { model | page = toPage page }, Cmd.map toMsg cmd )


holdsWork : Page -> Bool
holdsWork page =
    case page of
        EditorPage editor ->
            Editor.unsaved editor

        _ ->
            False


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 10000 Tick
        , case model.page of
            EditorPage page ->
                Sub.map EditorSaid (Editor.subscriptions page)

            DocumentsPage page ->
                Sub.map DocumentsSaid (Documents.subscriptions page)

            _ ->
                Sub.none
        ]


view : Model -> Browser.Document Msg
view model =
    case model.page of
        LoginPage page ->
            { title = "Sign in to Folio", body = [ Html.map LoginSaid (Login.view page) ] }

        DocumentsPage page ->
            { title = "Documents, Folio", body = [ Html.map DocumentsSaid (Documents.view model.clock page) ] }

        EditorPage page ->
            { title = Layout.title page ++ ", Folio", body = [ Html.map EditorSaid (Layout.view model.clock page) ] }

        AccountPage page ->
            { title = "Your account, Folio", body = [ Html.map AccountSaid (Account.view page) ] }

        RecoverPage page ->
            { title = "Choose a password, Folio", body = [ Html.map RecoverSaid (Recover.view page) ] }

        ConfirmPage page ->
            { title = "Confirm your address, Folio", body = [ Html.map ConfirmSaid (Confirm.view page) ] }

        InvitationPage page ->
            { title = "Invitation, Folio", body = [ Html.map InvitationSaid (Invitation.view page) ] }

        MissingPage ->
            { title = "Not found, Folio", body = [ Frame.missing ] }
