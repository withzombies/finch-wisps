module Page.Documents exposing (Model, Msg, init, subscriptions, update, view)

{-| Your documents, and a button to start one.
-}

import Access exposing (Person, Role(..))
import Api exposing (Listing, Problem)
import Browser.Navigation as Nav
import Device
import Html exposing (Html, a, button, div, h1, header, input, label, li, main_, p, span, text, ul)
import Html.Attributes exposing (accept, attribute, class, disabled, href, id, type_)
import Html.Events exposing (on, onClick)
import Icon
import Json.Decode as Decode
import Route
import When exposing (Clock)


{-| `unsent` lists documents with edits that signing out would lose, once that was
asked. `kept` lists the ones that open without a connection.
-}
type alias Model =
    { key : Nav.Key, person : Maybe Person, listings : Maybe (List Listing), busy : Bool, problem : Maybe Problem, unsent : List { id : String, title : String }, kept : List { id : String, title : String } }


type Msg
    = GotPerson (Result Problem Person)
    | GotListings (Result Problem (List Listing))
    | NewPressed
    | FileChosen String
    | Created (Result Problem String)
    | SignOutPressed
    | SignOutAnyway
    | StayPressed
    | DeviceSaid Device.Event
    | SignedOut (Result Problem ())
    | Retry


init : Nav.Key -> ( Model, Cmd Msg )
init key =
    ( { key = key, person = Nothing, listings = Nothing, busy = False, problem = Nothing, unsent = [], kept = [] }, load )


load : Cmd Msg
load =
    Cmd.batch [ Api.me GotPerson, Api.documents GotListings ]


subscriptions : Model -> Sub Msg
subscriptions _ =
    Device.events DeviceSaid


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotPerson (Ok person) ->
            ( { model | person = Just person }, Device.signedIn person )

        GotListings (Ok listings) ->
            ( { model | listings = Just listings }, Cmd.none )

        NewPressed ->
            ( { model | busy = True, problem = Nothing }, Api.createDocument "" Created )

        -- The script keeps the file itself until the document opens.
        FileChosen name ->
            ( { model | busy = True, problem = Nothing }, Api.createDocument (withoutKind name) Created )

        Created (Ok id) ->
            ( model, Nav.pushUrl model.key (Route.toString (Route.Document id)) )

        SignOutPressed ->
            ( { model | busy = True }, Device.unsent )

        DeviceSaid (Device.Unsent []) ->
            ( model, Api.signOut SignedOut )

        DeviceSaid (Device.Unsent waiting) ->
            ( { model | busy = False, unsent = waiting }, Cmd.none )

        DeviceSaid (Device.Library kept) ->
            ( { model | kept = kept }, Cmd.none )

        DeviceSaid _ ->
            ( model, Cmd.none )

        SignOutAnyway ->
            ( { model | busy = True, unsent = [] }, Api.signOut SignedOut )

        StayPressed ->
            ( { model | unsent = [] }, Cmd.none )

        SignedOut (Ok ()) ->
            ( model, Cmd.batch [ Device.signedOut, Nav.pushUrl model.key (Route.login Route.Documents) ] )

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
        ( { model | busy = False, problem = Just problem }
        , if problem.status == 0 then
            Device.library

          else
            Cmd.none
        )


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
                , div [ class "row" ]
                    [ label [ class "secondary import", attribute "aria-disabled" (yesNo model.busy) ]
                        [ text "Import a file"
                        , input [ type_ "file", id "import-file", class "hidden", accept ".docx,.html,.htm,.md,.markdown,.txt,.zip", disabled model.busy, on "change" (Decode.map FileChosen (Decode.at [ "target", "files", "0", "name" ] Decode.string)) ] []
                        ]
                    , button [ type_ "button", class "primary with-icon", disabled model.busy, onClick NewPressed ]
                        [ Icon.view "plus", text "New document" ]
                    ]
                ]
            , if List.isEmpty model.unsent then
                text ""

              else
                div [ class "problem unsent", attribute "role" "alert" ]
                    [ p [] [ text "This browser holds edits that were never sent. Signing out deletes them. Open these documents while connected to send them first:" ]
                    , ul [] (List.map keptLink model.unsent)
                    , div [ class "row" ]
                        [ button [ type_ "button", class "primary", onClick StayPressed ] [ text "Stay signed in" ]
                        , button [ type_ "button", class "secondary", onClick SignOutAnyway ] [ text "Delete them and sign out" ]
                        ]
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
                    if not (List.isEmpty model.kept) then
                        div []
                            [ p [ class "hint" ] [ text "These are kept in this browser and open without a connection:" ]
                            , ul [ class "listings" ] (List.map keptLink model.kept)
                            ]

                    else if model.problem == Nothing then
                        p [ class "hint", attribute "role" "status" ] [ text "Loading…" ]

                    else
                        text ""
            ]
        ]


yesNo : Bool -> String
yesNo on =
    if on then
        "true"

    else
        "false"


withoutKind : String -> String
withoutKind name =
    case List.reverse (String.split "." name) of
        _ :: (_ :: _) as parts ->
            List.drop 1 parts |> List.reverse |> String.join "."

        _ ->
            name


keptLink : { id : String, title : String } -> Html Msg
keptLink each =
    li [] [ a [ href (Route.toString (Route.Document each.id)) ] [ span [ class "name" ] [ text each.title ] ] ]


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
