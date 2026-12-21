module Page.Documents exposing (Model, Msg, init, update, view)

{-| Your documents, and a button to start one.
-}

import Access exposing (Person, Role(..))
import Api exposing (Listing, Problem)
import Browser.Navigation as Nav
import Html exposing (Html, a, button, div, h1, header, li, main_, p, span, text, ul)
import Html.Attributes exposing (attribute, class, disabled, href, type_)
import Html.Events exposing (onClick)
import Icon
import Route
import When exposing (Clock)


type alias Model =
    { key : Nav.Key, person : Maybe Person, listings : Maybe (List Listing), busy : Bool, problem : Maybe Problem }


type Msg
    = GotPerson (Result Problem Person)
    | GotListings (Result Problem (List Listing))
    | NewPressed
    | Created (Result Problem String)
    | SignOutPressed
    | SignedOut (Result Problem ())
    | Retry


init : Nav.Key -> ( Model, Cmd Msg )
init key =
    ( { key = key, person = Nothing, listings = Nothing, busy = False, problem = Nothing }, load )


load : Cmd Msg
load =
    Cmd.batch [ Api.me GotPerson, Api.documents GotListings ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotPerson (Ok person) ->
            ( { model | person = Just person }, Cmd.none )

        GotListings (Ok listings) ->
            ( { model | listings = Just listings }, Cmd.none )

        NewPressed ->
            ( { model | busy = True, problem = Nothing }, Api.createDocument "" Created )

        Created (Ok id) ->
            ( model, Nav.pushUrl model.key (Route.toString (Route.Document id)) )

        SignOutPressed ->
            ( { model | busy = True }, Api.signOut SignedOut )

        SignedOut (Ok ()) ->
            ( model, Nav.pushUrl model.key (Route.login Route.Documents) )

        Retry ->
            ( { model | problem = Nothing }, load )

        GotPerson (Err problem) ->
            failed problem model

        GotListings (Err problem) ->
            failed problem model

        Created (Err problem) ->
            failed problem model

        SignedOut (Err problem) ->
            failed problem model


failed : Problem -> Model -> ( Model, Cmd Msg )
failed problem model =
    if Api.isSignedOut problem then
        ( model, Nav.replaceUrl model.key (Route.login Route.Documents) )

    else
        ( { model | busy = False, problem = Just problem }, Cmd.none )


view : Clock -> Model -> Html Msg
view clock model =
    div [ class "library" ]
        [ header []
            [ p [ class "wordmark" ] [ text "Folio" ]
            , div [ class "account" ]
                [ span [] [ text (Maybe.withDefault "" (Maybe.map .display model.person)) ]
                , a [ class "quiet", href (Route.toString Route.Account) ] [ text "Account" ]
                , button [ type_ "button", class "quiet", onClick SignOutPressed ] [ text "Sign out" ]
                ]
            ]
        , main_ []
            [ div [ class "heading" ]
                [ h1 [] [ text "Documents" ]
                , button [ type_ "button", class "primary with-icon", disabled model.busy, onClick NewPressed ]
                    [ Icon.view "plus", text "New document" ]
                ]
            , case model.problem of
                Just problem ->
                    div [ class "problem", attribute "role" "alert" ]
                        [ p [] [ text problem.reason ], button [ type_ "button", class "secondary", onClick Retry ] [ text "Try again" ] ]

                Nothing ->
                    text ""
            , case model.listings of
                Just [] ->
                    div [ class "empty" ]
                        [ p [] [ text "Nothing here yet." ]
                        , p [ class "hint" ] [ text "Documents you create, and ones other people share with you by name, appear on this page." ]
                        ]

                Just listings ->
                    ul [ class "listings" ] (List.map (listing clock) listings)

                Nothing ->
                    if model.problem == Nothing then
                        p [ class "hint", attribute "role" "status" ] [ text "Loading…" ]

                    else
                        text ""
            ]
        ]


listing : Clock -> Listing -> Html Msg
listing clock each =
    li []
        [ a [ href (Route.toString (Route.Document each.id)) ]
            [ span [ class "name" ] [ text each.title ]
            , span [ class "when" ] [ text (When.ago clock each.changed) ]
            , span [ class "from" ] [ text (origin each) ]
            ]
        ]


origin : Listing -> String
origin each =
    case each.role of
        Owner ->
            "Yours"

        Editor ->
            "From " ++ each.owner ++ ", you can edit"

        Commenter ->
            "From " ++ each.owner ++ ", you can comment"

        Viewer ->
            "From " ++ each.owner ++ ", you can view"
