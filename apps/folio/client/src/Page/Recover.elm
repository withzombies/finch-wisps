module Page.Recover exposing (Model, Msg, choose, forgot, update, view)

{-| Getting back in without the password: ask for a link by mail, then follow it
and choose a new one.
-}

import Api exposing (Problem)
import Api.Account as Account
import Field
import Html exposing (Html, a, form, h1, main_, p, text)
import Html.Attributes exposing (attribute, autofocus, class, href)
import Html.Events exposing (onSubmit)
import Route


type alias Model =
    { stage : Stage, typed : String, busy : Bool, problem : Maybe Problem }


{-| `Choosing` holds the token from the link, and `Done` the name of the account.
-}
type Stage
    = Asking
    | Asked
    | Choosing String
    | Done String


type Msg
    = Typed String
    | Submitted
    | Sent (Result Problem ())
    | Changed (Result Problem String)


forgot : Model
forgot =
    { stage = Asking, typed = "", busy = False, problem = Nothing }


choose : String -> Model
choose token =
    { forgot | stage = Choosing token }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Typed text ->
            ( { model | typed = text }, Cmd.none )

        Submitted ->
            ( { model | busy = True, problem = Nothing }
            , case model.stage of
                Choosing token ->
                    Account.reset { token = token, password = model.typed } Changed

                _ ->
                    Account.forgot (String.trim model.typed) Sent
            )

        Sent (Ok ()) ->
            ( { model | busy = False, stage = Asked }, Cmd.none )

        Changed (Ok name) ->
            ( { model | busy = False, stage = Done name, typed = "" }, Cmd.none )

        Sent (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )

        Changed (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )


view : Model -> Html Msg
view model =
    main_ [ class "login" ]
        [ p [ class "wordmark" ] [ text "Folio" ]
        , case model.stage of
            Asking ->
                form [ onSubmit Submitted ]
                    [ h1 [] [ text "Forgot your password?" ]
                    , Field.view
                        { name = "address", label = "Email address", hint = "The one you confirmed for your account.", kind = "email", complete = "email" }
                        (Field.about "address" model.problem)
                        model.typed
                        Typed
                        [ autofocus True ]
                    , Field.trouble [ "address" ] model.problem
                    , Field.submit model.busy "Send me a link"
                    ]

            Asked ->
                Html.section [ class "card", attribute "role" "status" ]
                    [ h1 [] [ text "Look in your inbox" ]
                    , p [] [ text ("If an account uses " ++ String.trim model.typed ++ ", a link to choose a new password is on its way there. It works for an hour.") ]
                    ]

            Choosing _ ->
                form [ onSubmit Submitted ]
                    [ h1 [] [ text "Choose a new password" ]
                    , Field.view
                        { name = "password", label = "New password", hint = "At least 10 characters. You will be signed out everywhere.", kind = "password", complete = "new-password" }
                        (Field.about "password" model.problem)
                        model.typed
                        Typed
                        [ autofocus True ]
                    , Field.trouble [ "password" ] model.problem
                    , Field.submit model.busy "Change password"
                    ]

            Done name ->
                Html.section [ class "card", attribute "role" "status" ]
                    [ h1 [] [ text "Password changed" ]
                    , p [] [ text ("Sign in as " ++ name ++ " with your new password.") ]
                    ]
        , p [ class "switch" ] (links model.stage)
        ]


links : Stage -> List (Html Msg)
links stage =
    let
        signIn =
            a [ class "link", href (Route.login Route.Documents) ] [ text "Sign in" ]
    in
    case stage of
        Choosing _ ->
            [ text "Link no longer working? ", a [ class "link", href (Route.toString Route.Forgot) ] [ text "Get a new one" ] ]

        _ ->
            [ signIn ]
