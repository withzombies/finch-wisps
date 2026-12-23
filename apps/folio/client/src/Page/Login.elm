module Page.Login exposing (Model, Msg, init, update, view)

{-| Sign in, or create an account, then go on to the page that was asked for.
-}

import Access exposing (Person)
import Api exposing (Problem)
import Browser.Navigation as Nav
import Device
import Field
import Html exposing (Html, a, button, div, form, h1, main_, p, text)
import Html.Attributes exposing (autofocus, class, href, required, type_)
import Html.Events exposing (onClick, onSubmit)
import Route


type alias Model =
    { key : Nav.Key
    , next : Maybe String
    , joining : Bool
    , name : String
    , display : String
    , password : String
    , email : String
    , busy : Bool
    , problem : Maybe Problem
    }


type Msg
    = NameTyped String
    | DisplayTyped String
    | PasswordTyped String
    | EmailTyped String
    | Switched
    | Submitted
    | Answered (Result Problem Person)


init : Nav.Key -> Maybe String -> Model
init key next =
    { key = key, next = next, joining = False, name = "", display = "", password = "", email = "", busy = False, problem = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NameTyped name ->
            ( { model | name = name }, Cmd.none )

        DisplayTyped display ->
            ( { model | display = display }, Cmd.none )

        PasswordTyped password ->
            ( { model | password = password }, Cmd.none )

        EmailTyped email ->
            ( { model | email = email }, Cmd.none )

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
                Api.signUp { name = name, display = model.display, password = model.password, email = String.trim model.email } Answered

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
            , Field.view { name = "name", label = "Name", hint = nameHint model.joining, kind = "text", complete = "username" } (Field.about "name" model.problem) model.name NameTyped [ autofocus True ]
            , if model.joining then
                Field.view { name = "display", label = "Name to show others", hint = "Optional. For example, Ada Lovelace.", kind = "text", complete = "name" } (Field.about "display" model.problem) model.display DisplayTyped [ required False ]

              else
                text ""
            , Field.view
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
                (Field.about "password" model.problem)
                model.password
                PasswordTyped
                []
            , if model.joining then
                Field.view { name = "email", label = "Email", hint = "Optional. It lets you choose a new password if you forget this one.", kind = "email", complete = "email" } (Field.about "email" model.problem) model.email EmailTyped [ required False ]

              else
                text ""
            , Field.trouble [ "name", "display", "password", "email" ] model.problem
            , Field.submit model.busy
                (if model.joining then
                    "Create account"

                 else
                    "Sign in"
                )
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
        , if model.joining then
            text ""

          else
            p [ class "switch" ] [ a [ class "link", href (Route.toString Route.Forgot) ] [ text "Forgot your password?" ] ]
        ]


nameHint : Bool -> String
nameHint joining =
    if joining then
        "Letters, digits, dots and dashes. You sign in with this, and others use it to share with you."

    else
        ""
