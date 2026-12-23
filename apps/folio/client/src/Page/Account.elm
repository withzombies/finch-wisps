module Page.Account exposing (Model, Msg, init, update, view)

{-| Your own account: names, address, password, and the browsers signed in.
-}

import Access exposing (Person)
import Api exposing (Problem)
import Api.Account as Account exposing (Account)
import Browser.Navigation as Nav
import Field
import Html exposing (Html, a, button, div, form, h1, h2, header, main_, p, section, text)
import Html.Attributes exposing (attribute, class, disabled, href, required, type_)
import Html.Events exposing (onClick, onSubmit)
import Route


type alias Model =
    { key : Nav.Key
    , account : Maybe Account
    , name : String
    , display : String
    , address : String
    , addressPassword : String
    , current : String
    , password : String
    , busy : Bool

    -- What the last answer was, beside the form it belongs to.
    , said : Maybe ( Part, Result Problem String )
    }


type Part
    = Whole
    | Names
    | Email
    | Password
    | Sessions


type Msg
    = Loaded (Result Problem Account)
    | NameTyped String
    | DisplayTyped String
    | AddressTyped String
    | AddressPasswordTyped String
    | CurrentTyped String
    | PasswordTyped String
    | Save Part
    | RemoveEmail
    | Changed Part (Result Problem Account)
    | Renewed Part (Result Problem Person)


init : Nav.Key -> ( Model, Cmd Msg )
init key =
    ( { key = key, account = Nothing, name = "", display = "", address = "", addressPassword = "", current = "", password = "", busy = False, said = Nothing }
    , Account.account Loaded
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Loaded (Ok account) ->
            ( filled account model, Cmd.none )

        NameTyped text ->
            ( { model | name = text }, Cmd.none )

        DisplayTyped text ->
            ( { model | display = text }, Cmd.none )

        AddressTyped text ->
            ( { model | address = text }, Cmd.none )

        AddressPasswordTyped text ->
            ( { model | addressPassword = text }, Cmd.none )

        CurrentTyped text ->
            ( { model | current = text }, Cmd.none )

        PasswordTyped text ->
            ( { model | password = text }, Cmd.none )

        Save part ->
            ( { model | busy = True, said = Nothing }, save part model )

        RemoveEmail ->
            ( { model | busy = True, said = Nothing }
            , Account.setEmail { address = "", password = model.addressPassword } (Changed Email)
            )

        Changed part (Ok account) ->
            ( { model | busy = False, addressPassword = "", said = Just ( part, Ok (news part account) ) } |> filled account, Cmd.none )

        Renewed part (Ok _) ->
            ( { model
                | busy = False
                , current = ""
                , password = ""
                , said =
                    Just
                        ( part
                        , Ok
                            (if part == Password then
                                "Password changed. Your other browsers are signed out."

                             else
                                "Your other browsers are signed out."
                            )
                        )
              }
            , Cmd.none
            )

        Loaded (Err problem) ->
            failed Whole problem model

        Changed part (Err problem) ->
            failed part problem model

        Renewed part (Err problem) ->
            failed part problem model


save : Part -> Model -> Cmd Msg
save part model =
    case part of
        Names ->
            Account.rename { name = String.toLower (String.trim model.name), display = model.display } (Changed Names)

        Email ->
            Account.setEmail { address = String.trim model.address, password = model.addressPassword } (Changed Email)

        Password ->
            Account.changePassword { current = model.current, password = model.password } (Renewed Password)

        Sessions ->
            Account.signOutOthers (Renewed Sessions)

        Whole ->
            Account.account Loaded


news : Part -> Account -> String
news part account =
    case ( part, account.pending, account.email ) of
        ( Email, Just pending, _ ) ->
            "Open the link we sent to " ++ pending ++ " to confirm it."

        ( Email, Nothing, Nothing ) ->
            "Address removed."

        _ ->
            "Saved."


filled : Account -> Model -> Model
filled account model =
    { model | account = Just account, name = account.person.name, display = account.person.display, address = "" }


failed : Part -> Problem -> Model -> ( Model, Cmd Msg )
failed part problem model =
    if Api.isSignedOut problem then
        ( model, Nav.replaceUrl model.key (Route.login Route.Account) )

    else
        ( { model | busy = False, said = Just ( part, Err problem ) }, Cmd.none )


view : Model -> Html Msg
view model =
    div [ class "library" ]
        [ header [] [ p [ class "wordmark" ] [ text "Folio" ], a [ class "quiet", href Route.home ] [ text "Your documents" ] ]
        , main_ [ class "settings" ]
            [ div [ class "heading" ] [ h1 [] [ text "Your account" ] ]
            , outcome Whole model
            , case model.account of
                Just account ->
                    div [] [ names model, email account model, password model, sessions model ]

                Nothing ->
                    text ""
            ]
        ]


names : Model -> Html Msg
names model =
    card Names "Name" model <|
        [ Field.view { name = "name", label = "Name", hint = "You sign in with this, and others use it to share with you.", kind = "text", complete = "username" } (wrong Names "name" model) model.name NameTyped []
        , Field.view (Field.plain "display" "Name to show others" "text" "name") (wrong Names "display" model) model.display DisplayTyped [ required False ]
        , save_ model "Save names"
        ]


email : Account -> Model -> Html Msg
email account model =
    card Email "Email" model <|
        [ p []
            [ text
                (case ( account.email, account.pending ) of
                    ( Just address, _ ) ->
                        address

                    ( Nothing, Just _ ) ->
                        "Your address is not confirmed yet."

                    ( Nothing, Nothing ) ->
                        "Without an address, nobody can help you back in if you forget your password."
                )
            ]
        , case account.pending of
            Just pending ->
                p [ class "hint" ] [ text ("Waiting for you to open the link sent to " ++ pending ++ ".") ]

            Nothing ->
                text ""
        , if List.isEmpty account.former then
            text ""

          else
            p [ class "hint" ] [ text ("For a week after a change, " ++ String.join " and " account.former ++ " can still be used to choose a new password.") ]
        , Field.view (Field.plain "address" "New address" "email" "email") (wrong Email "address" model) model.address AddressTyped []
        , Field.view (Field.plain "address-password" "Current password" "password" "current-password") (wrong Email "password" model) model.addressPassword AddressPasswordTyped []
        , div [ class "row" ]
            [ save_ model "Send a link to confirm"
            , if account.email /= Nothing || account.pending /= Nothing then
                button [ type_ "button", class "secondary", disabled (model.busy || model.addressPassword == ""), onClick RemoveEmail ] [ text "Remove address" ]

              else
                text ""
            ]
        ]


password : Model -> Html Msg
password model =
    card Password "Password" model <|
        [ Field.view (Field.plain "current" "Current password" "password" "current-password") (wrong Password "current" model) model.current CurrentTyped []
        , Field.view { name = "password", label = "New password", hint = "At least 10 characters. This signs out your other browsers.", kind = "password", complete = "new-password" } (wrong Password "password" model) model.password PasswordTyped []
        , save_ model "Change password"
        ]


sessions : Model -> Html Msg
sessions model =
    card Sessions "Other browsers" model <|
        [ p [] [ text "Sign out everywhere except here, for example after using a computer that is not yours." ]
        , button [ type_ "submit", class "secondary", disabled model.busy ] [ text "Sign out other browsers" ]
        ]


card : Part -> String -> Model -> List (Html Msg) -> Html Msg
card part title model content =
    section [ class "card" ]
        [ h2 [] [ text title ], form [ onSubmit (Save part) ] content, outcome part model ]


{-| What the server calls the fields of a form.
-}
fieldsOf : Part -> List String
fieldsOf part =
    case part of
        Names ->
            [ "name", "display" ]

        Email ->
            [ "address", "password" ]

        Password ->
            [ "current", "password" ]

        _ ->
            []


wrong : Part -> String -> Model -> Maybe String
wrong part name model =
    case model.said of
        Just ( about, Err problem ) ->
            if about == part then
                Field.about name (Just problem)

            else
                Nothing

        _ ->
            Nothing


save_ : Model -> String -> Html Msg
save_ model label =
    button [ type_ "submit", class "primary", disabled model.busy ] [ text label ]


outcome : Part -> Model -> Html Msg
outcome part model =
    case model.said of
        Just ( about, Err problem ) ->
            if about == part then
                Field.trouble (fieldsOf part) (Just problem)

            else
                text ""

        Just ( about, Ok good ) ->
            if about == part then
                p [ class "good", attribute "role" "status" ] [ text good ]

            else
                text ""

        Nothing ->
            text ""
