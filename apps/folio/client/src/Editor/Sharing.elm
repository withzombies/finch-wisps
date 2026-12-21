module Editor.Sharing exposing (Model, Msg(..), init, load, update, view)

{-| The sharing dialog: who can open the document, and what they may do.
-}

import Access exposing (Role(..), roleName)
import Api exposing (Problem, Sharing)
import Api.Account as Account exposing (Invitation)
import Browser.Dom
import Html exposing (Html, button, div, form, h2, h3, header, input, label, li, option, p, select, span, text, ul)
import Html.Attributes exposing (attribute, class, disabled, for, id, name, selected, type_, value)
import Html.Events exposing (on, onClick, onInput, onSubmit, targetValue)
import Icon
import Json.Decode as Decode
import Ports
import Task


type alias Model =
    { document : String, sharing : Maybe Sharing, invitations : List Invitation, name : String, role : Role, busy : Bool, problem : Maybe Problem, said : String }


init : String -> Model
init document =
    { document = document, sharing = Nothing, invitations = [], name = "", role = Editor, busy = False, problem = Nothing, said = "" }


load : Model -> Cmd Msg
load model =
    Api.sharing model.document Got


type Msg
    = Got (Result Problem Sharing)
    | Added String (Result Problem Sharing)
    | GotInvitations (Result Problem (List Invitation))
    | Invited String (Result Problem (List Invitation))
    | Withdraw String
    | Named String
    | Picked Role
    | Add
    | Change String (Maybe Role)
    | SetLink (Maybe Role)
    | Copy
    | Close
    | Focused


update : String -> Msg -> Model -> ( Model, Cmd Msg )
update address msg model =
    case msg of
        Got (Ok sharing) ->
            ( { model | sharing = Just sharing, busy = False, problem = Nothing }
            , if model.sharing == Nothing && sharing.role == Owner then
                Account.invitations model.document GotInvitations

              else
                Cmd.none
            )

        Got (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )

        Added person (Ok sharing) ->
            ( { model | sharing = Just sharing, name = "", busy = False, problem = Nothing, said = person ++ " can now open this document." }
            , Task.attempt (\_ -> Focused) (Browser.Dom.focus "share-name")
            )

        Added person (Err problem) ->
            ( { model
                | busy = False
                , problem =
                    Just
                        (if problem.status == 404 then
                            { problem | reason = "Nobody here is called “" ++ person ++ "”. Use the name they sign in with." }

                         else
                            problem
                        )
              }
            , Cmd.none
            )

        GotInvitations (Ok invitations) ->
            ( { model | invitations = invitations, busy = False, problem = Nothing }, Cmd.none )

        GotInvitations (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )

        Invited guest (Ok invitations) ->
            ( { model | invitations = invitations, name = "", busy = False, problem = Nothing, said = "An invitation is on its way to " ++ guest ++ "." }
            , Task.attempt (\_ -> Focused) (Browser.Dom.focus "share-name")
            )

        Invited _ (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )

        Withdraw id ->
            ( { model | busy = True, said = "" }, Account.withdraw model.document id GotInvitations )

        Named name ->
            ( { model | name = name, problem = Nothing }, Cmd.none )

        Picked role ->
            ( { model | role = role }, Cmd.none )

        Add ->
            let
                person =
                    String.toLower (String.trim model.name)
            in
            if person == "" then
                ( model, Cmd.none )

            else if String.contains "@" person then
                -- As typed, since capitals may matter to the receiving server.
                ( { model | busy = True, said = "" }
                , Account.invite model.document (String.trim model.name) model.role (Invited (String.trim model.name))
                )

            else
                ( { model | busy = True, said = "" }, Api.share model.document person (Just model.role) (Added person) )

        Change person role ->
            ( { model | busy = True, said = "" }, Api.share model.document person role Got )

        SetLink role ->
            ( { model | busy = True, said = "" }, Api.setLink model.document role Got )

        Copy ->
            ( { model | said = "Link copied." }, Ports.copy address )

        Close ->
            ( model, Cmd.none )

        Focused ->
            ( model, Cmd.none )


view : Model -> Html Msg
view model =
    Html.node "dialog"
        [ id "sharing", attribute "aria-labelledby" "sharing-title", on "close" (Decode.succeed Close) ]
        [ header []
            [ h2 [ id "sharing-title" ] [ text "Share this document" ]
            , button [ type_ "button", class "tool", attribute "aria-label" "Close", onClick Close ] [ Icon.view "close" ]
            ]
        , case model.sharing of
            Just sharing ->
                people (sharing.role == Owner) model sharing

            Nothing ->
                p [ class "hint" ] [ text "Loading…" ]
        , p [ class "problem", attribute "role" "alert" ] [ text (Maybe.withDefault "" (Maybe.map .reason model.problem)) ]
        , p [ class "hint", attribute "role" "status" ] [ text model.said ]
        ]


people : Bool -> Model -> Sharing -> Html Msg
people owner model sharing =
    div []
        [ if owner then
            form [ class "share-form", onSubmit Add ]
                [ label [ for "share-name" ] [ text "Add someone by the name they sign in with, or by email" ]
                , div [ class "row" ]
                    [ input
                        [ id "share-name"
                        , type_ "text"
                        , attribute "autocapitalize" "off"
                        , attribute "autocomplete" "off"
                        , attribute "spellcheck" "false"
                        , value model.name
                        , onInput Named
                        ]
                        []
                    , roles "New person’s access" model.role [ Viewer, Commenter, Editor ] Picked
                    , button [ type_ "submit", class "primary", disabled (model.busy || String.trim model.name == "") ] [ text "Add" ]
                    ]
                ]

          else
            p [ class "hint" ] [ text "Only the owner can change who has access." ]
        , h3 [] [ text "People with access" ]
        , ul [ class "members" ] (List.map (member owner) sharing.members)
        , if List.isEmpty model.invitations then
            text ""

          else
            div []
                [ h3 [] [ text "Invited by email" ]
                , ul [ class "members" ] (List.map (invitation model.busy) model.invitations)
                ]
        , h3 [ id "link-title" ] [ text "Anyone with the link" ]
        , div [ class "row spread" ]
            [ if owner then
                linkSelect sharing.link

              else
                span [] [ text (linkText sharing.link) ]
            , button [ type_ "button", class "secondary", onClick Copy ] [ text "Copy link" ]
            ]
        , p [ class "hint" ] [ text "They still need to sign in." ]
        ]


member : Bool -> Api.Member -> Html Msg
member owner { person, role } =
    li []
        [ div [ class "person" ]
            [ span [ class "who" ] [ text person.display ]
            , span [ class "when" ] [ text person.name ]
            ]
        , if owner && role /= Owner then
            div [ class "row" ]
                [ roles ("Access for " ++ person.display) role [ Viewer, Commenter, Editor ] (Just >> Change person.name)
                , button [ type_ "button", class "tool", attribute "aria-label" ("Remove " ++ person.display), onClick (Change person.name Nothing) ]
                    [ Icon.view "close" ]
                ]

          else
            span [ class "role" ] [ text (roleText role) ]
        ]


invitation : Bool -> Invitation -> Html Msg
invitation busy { id, address, role } =
    li []
        [ div [ class "person" ] [ span [ class "who" ] [ text address ] ]
        , div [ class "row" ]
            [ span [ class "role" ] [ text (roleText role) ]
            , button [ type_ "button", class "quiet", attribute "aria-label" ("Withdraw the invitation to " ++ address), disabled busy, onClick (Withdraw id) ] [ text "Withdraw" ]
            ]
        ]


roles : String -> Role -> List Role -> (Role -> Msg) -> Html Msg
roles label_ now choices toMsg =
    let
        pick shown =
            choices
                |> List.filter (\role -> roleName role == shown)
                |> List.head
                |> Maybe.map (toMsg >> Decode.succeed)
                |> Maybe.withDefault (Decode.fail "unknown role")
    in
    select [ attribute "aria-label" label_, on "change" (targetValue |> Decode.andThen pick) ]
        (List.map (\role -> option [ value (roleName role), selected (role == now) ] [ text (roleText role) ]) choices)


linkSelect : Maybe Role -> Html Msg
linkSelect now =
    let
        choices =
            [ Nothing, Just Viewer, Just Commenter, Just Editor ]

        name_ choice =
            Maybe.withDefault "" (Maybe.map roleName choice)

        pick shown =
            choices
                |> List.filter (\choice -> name_ choice == shown)
                |> List.head
                |> Maybe.map (SetLink >> Decode.succeed)
                |> Maybe.withDefault (Decode.fail "unknown role")
    in
    select [ attribute "aria-labelledby" "link-title", on "change" (targetValue |> Decode.andThen pick) ]
        (List.map (\choice -> option [ value (name_ choice), selected (choice == now) ] [ text (linkText choice) ]) choices)


roleText : Role -> String
roleText role =
    case role of
        Viewer ->
            "Can view"

        Commenter ->
            "Can comment"

        Editor ->
            "Can edit"

        Owner ->
            "Owner"


linkText : Maybe Role -> String
linkText role =
    case role of
        Nothing ->
            "Has no access"

        Just some ->
            roleText some
