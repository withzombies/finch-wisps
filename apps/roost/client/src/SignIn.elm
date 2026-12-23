module SignIn exposing (Model, Msg, init, update, view)

{-| Signing in, or making an account.
-}

import Api exposing (Account, Problems)
import Form
import Html exposing (Html, button, form, h1, main_, p, text)
import Html.Attributes exposing (class, disabled, type_)
import Html.Events exposing (onClick, onSubmit)


type alias Model =
    { isNew : Bool, name : String, shown : String, password : String, isBusy : Bool, problems : Maybe Problems }


type Msg
    = NameTyped String
    | ShownTyped String
    | PasswordTyped String
    | OtherPressed
    | Sent
    | Answered (Result Problems Account)


init : Model
init =
    { isNew = False, name = "", shown = "", password = "", isBusy = False, problems = Nothing }


{-| The third part is the account, once somebody is signed in.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe Account )
update msg model =
    case msg of
        NameTyped name ->
            ( { model | name = name }, Cmd.none, Nothing )

        ShownTyped shown ->
            ( { model | shown = shown }, Cmd.none, Nothing )

        PasswordTyped password ->
            ( { model | password = password }, Cmd.none, Nothing )

        OtherPressed ->
            ( { model | isNew = not model.isNew, problems = Nothing }, Cmd.none, Nothing )

        Sent ->
            ( { model | isBusy = True, problems = Nothing }
            , if model.isNew then
                Api.signUp { name = model.name, shown = model.shown, password = model.password } Answered

              else
                Api.signIn { name = model.name, password = model.password } Answered
            , Nothing
            )

        Answered (Ok account) ->
            ( init, Cmd.none, Just account )

        Answered (Err problems) ->
            ( { model | isBusy = False, problems = Just problems }, Cmd.none, Nothing )


view : Model -> Html Msg
view model =
    let
        problem field =
            Maybe.andThen (Api.problemWith field) model.problems

        hint words =
            if model.isNew then
                words

            else
                ""
    in
    main_ [ class "card" ]
        [ h1 []
            [ text
                (if model.isNew then
                    "Make an account"

                 else
                    "Sign in to Roost"
                )
            ]
        , form [ onSubmit Sent ]
            [ Form.text { id = "name", label = "Name to sign in with", kind = "text", complete = "username", hint = hint "Letters a to z, digits, dots or dashes.", value = model.name, problem = problem "name", onInput = NameTyped }
            , if model.isNew then
                Form.text { id = "shown", label = "Name that others see", kind = "text", complete = "name", hint = "", value = model.shown, problem = problem "shown", onInput = ShownTyped }

              else
                text ""
            , Form.text
                { id = "password"
                , label = "Password"
                , kind = "password"
                , complete =
                    if model.isNew then
                        "new-password"

                    else
                        "current-password"
                , hint = hint "At least 10 characters."
                , value = model.password
                , problem = problem "password"
                , onInput = PasswordTyped
                }
            , button [ class "primary", disabled model.isBusy ]
                [ text
                    (if model.isNew then
                        "Make the account"

                     else
                        "Sign in"
                    )
                ]
            , Form.problem (Maybe.withDefault "" (Maybe.map .about model.problems))
            ]
        , button [ class "secondary", type_ "button", onClick OtherPressed ]
            [ text
                (if model.isNew then
                    "I have an account"

                 else
                    "I am new here"
                )
            ]
        ]
