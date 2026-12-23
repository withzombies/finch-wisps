module Page.Invitation exposing (Model, Msg, init, update, view)

{-| Where the link in an invitation leads. It says what is offered and which
account will take it, and changes nothing until that is accepted.
-}

import Access exposing (Person, Role(..))
import Api exposing (Problem)
import Api.Account as Account exposing (Offer)
import Browser.Navigation as Nav
import Device
import Field
import Html exposing (Html, a, button, div, h1, main_, p, strong, text)
import Html.Attributes exposing (attribute, class, disabled, href, type_)
import Html.Events exposing (onClick)
import Route


type alias Model =
    { key : Nav.Key
    , token : String
    , offer : Maybe Offer
    , visitor : Visitor
    , busy : Bool
    , problem : Maybe Problem
    }


type Visitor
    = Unknown
    | Stranger
    | Known Person


type Msg
    = GotOffer (Result Problem Offer)
    | GotPerson (Result Problem Person)
    | AcceptPressed
    | Accepted (Result Problem Offer)
    | OtherPressed
    | SignedOut (Result Problem ())


init : Nav.Key -> String -> ( Model, Cmd Msg )
init key token =
    ( { key = key, token = token, offer = Nothing, visitor = Unknown, busy = False, problem = Nothing }
    , Cmd.batch [ Account.look token GotOffer, Api.me GotPerson ]
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotOffer (Ok offer) ->
            ( { model | offer = Just offer }, Cmd.none )

        GotOffer (Err problem) ->
            ( { model | problem = Just problem }, Cmd.none )

        GotPerson (Ok person) ->
            ( { model | visitor = Known person }, Cmd.none )

        GotPerson (Err problem) ->
            if Api.isSignedOut problem then
                ( { model | visitor = Stranger }, Cmd.none )

            else
                ( { model | problem = Just problem }, Cmd.none )

        AcceptPressed ->
            ( { model | busy = True, problem = Nothing }, Account.accept model.token Accepted )

        Accepted (Ok offer) ->
            ( model, Nav.replaceUrl model.key (Route.toString (Route.Document offer.document)) )

        Accepted (Err problem) ->
            if Api.isSignedOut problem then
                ( { model | busy = False, visitor = Stranger }, Cmd.none )

            else
                ( { model | busy = False, problem = Just problem }, Cmd.none )

        OtherPressed ->
            ( { model | busy = True, problem = Nothing }, Api.signOut SignedOut )

        SignedOut (Ok ()) ->
            ( model, Cmd.batch [ Device.replaced, Nav.pushUrl model.key (Route.login (Route.Invite model.token)) ] )

        SignedOut (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )


view : Model -> Html Msg
view model =
    main_ [ class "login" ]
        [ p [ class "wordmark" ] [ text "Folio" ]
        , Html.section [ class "card" ]
            (case ( model.offer, model.problem ) of
                ( Just offer, _ ) ->
                    [ h1 [] [ text offer.title ]
                    , p [] [ text (offer.from ++ " invites you to " ++ verb offer.role ++ " this document.") ]
                    , Field.trouble [] model.problem
                    , answer model
                    ]

                ( Nothing, Just problem ) ->
                    [ h1 [] [ text "This invitation cannot be opened" ]
                    , p [] [ text problem.reason ]
                    , p [] [ text "Ask the person who sent it for a new one." ]
                    ]

                ( Nothing, Nothing ) ->
                    [ p [ class "hint", attribute "role" "status" ] [ text "Loading…" ] ]
            )
        , p [ class "switch" ] [ a [ class "link", href Route.home ] [ text "Go to your documents" ] ]
        ]


answer : Model -> Html Msg
answer model =
    case model.visitor of
        Known person ->
            div [ class "choices" ]
                [ p [] [ text "You are signed in as ", strong [] [ text person.display ], text (" (" ++ person.name ++ ").") ]
                , button [ type_ "button", class "primary wide", disabled model.busy, onClick AcceptPressed ] [ text ("Accept as " ++ person.display) ]
                , button [ type_ "button", class "secondary wide", disabled model.busy, onClick OtherPressed ] [ text "Use another account" ]
                ]

        Stranger ->
            div [ class "choices" ]
                [ p [] [ text "Sign in or create an account first. Whichever account you use gets the access." ]
                , a [ class "primary wide", href (Route.login (Route.Invite model.token)) ] [ text "Continue" ]
                ]

        Unknown ->
            text ""


verb : Role -> String
verb role =
    case role of
        Viewer ->
            "read"

        Commenter ->
            "read and comment on"

        _ ->
            "edit"
