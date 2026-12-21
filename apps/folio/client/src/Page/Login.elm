module Page.Login exposing (Model, Msg, init, update, view)

{-| Sign in, or create an account, then go on to the page that was asked for.
-}

import Access exposing (Person)
import Api exposing (Problem)
import Browser.Navigation as Nav
import Device
import Html exposing (Html, button, div, form, h1, input, label, main_, p, text)
import Html.Attributes exposing (attribute, autofocus, class, disabled, for, id, required, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Route


type alias Model =
    { key : Nav.Key
    , next : Maybe String
    , joining : Bool
    , name : String
    , display : String
    , password : String
    , busy : Bool
    , problem : Maybe Problem
    }


type Msg
    = NameTyped String
    | DisplayTyped String
    | PasswordTyped String
    | Switched
    | Submitted
    | Answered (Result Problem Person)


init : Nav.Key -> Maybe String -> Model
init key next =
    { key = key, next = next, joining = False, name = "", display = "", password = "", busy = False, problem = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NameTyped name ->
            ( { model | name = name }, Cmd.none )

        DisplayTyped display ->
            ( { model | display = display }, Cmd.none )

        PasswordTyped password ->
            ( { model | password = password }, Cmd.none )

        Switched ->
            ( { model | joining = not model.joining, problem = Nothing }, Cmd.none )

        Submitted ->
            let
                -- Names are lower case, so nobody has to remember capitals.
                name =
                    String.toLower (String.trim model.name)
            in
            ( { model | busy = True, problem = Nothing }
            , if model.joining then
                Api.signUp { name = name, display = model.display, password = model.password } Answered

              else
                Api.signIn { name = name, password = model.password } Answered
            )

        Answered (Ok person) ->
            ( model, Cmd.batch [ Device.signedIn person, Nav.replaceUrl model.key (Route.after model.next) ] )

        Answered (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )


view : Model -> Html Msg
view model =
    main_ [ class "login" ]
        [ p [ class "wordmark" ] [ text "Folio" ]
        , form [ onSubmit Submitted ]
            [ h1 []
                [ text
                    (if model.joining then
                        "Create an account"

                     else
                        "Sign in"
                    )
                ]
            , field { name = "name", label = "Name", hint = nameHint model.joining, kind = "text", complete = "username" } model.name NameTyped [ autofocus True ]
            , if model.joining then
                field { name = "display", label = "Name to show others", hint = "Optional. For example, Ada Lovelace.", kind = "text", complete = "name" } model.display DisplayTyped [ required False ]

              else
                text ""
            , field
                { name = "password"
                , label = "Password"
                , hint =
                    if model.joining then
                        "At least 10 characters."

                    else
                        ""
                , kind = "password"
                , complete =
                    if model.joining then
                        "new-password"

                    else
                        "current-password"
                }
                model.password
                PasswordTyped
                []
            , p [ class "problem", attribute "role" "alert" ] [ text (Maybe.withDefault "" (Maybe.map .reason model.problem)) ]
            , button [ type_ "submit", class "primary wide", disabled model.busy ]
                [ text
                    (if model.joining then
                        "Create account"

                     else
                        "Sign in"
                    )
                ]
            ]
        , div [ class "switch" ]
            [ text
                (if model.joining then
                    "Already have an account? "

                 else
                    "New here? "
                )
            , button [ type_ "button", class "link", onClick Switched ]
                [ text
                    (if model.joining then
                        "Sign in"

                     else
                        "Create an account"
                    )
                ]
            ]
        ]


nameHint : Bool -> String
nameHint joining =
    if joining then
        "Letters, digits, dots and dashes. You sign in with this, and others use it to share with you."

    else
        ""


field : { name : String, label : String, hint : String, kind : String, complete : String } -> String -> (String -> Msg) -> List (Html.Attribute Msg) -> Html Msg
field { name, label, hint, kind, complete } now typed more =
    div [ class "field" ]
        [ Html.label [ for name ] [ text label ]
        , input
            ([ id name
             , type_ kind
             , Html.Attributes.name name
             , attribute "autocomplete" complete
             , attribute "autocapitalize" "off"
             , attribute "aria-describedby" (name ++ "-hint")
             , required True
             , value now
             , onInput typed
             ]
                ++ more
            )
            []
        , p [ class "hint", id (name ++ "-hint") ] [ text hint ]
        ]
