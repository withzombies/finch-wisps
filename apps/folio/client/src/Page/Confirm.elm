module Page.Confirm exposing (Model, Msg, init, update, view)

{-| Where the link in a confirmation letter leads. It takes a press of a button,
because some mail programs open every link to look for danger.
-}

import Api exposing (Problem)
import Api.Account as Account
import Field
import Html exposing (Html, a, form, h1, main_, p, text)
import Html.Attributes exposing (attribute, class, href)
import Html.Events exposing (onSubmit)
import Route


type alias Model =
    { token : String, busy : Bool, problem : Maybe Problem, done : Maybe { name : String, address : String } }


type Msg
    = Submitted
    | Confirmed (Result Problem { name : String, address : String })


init : String -> Model
init token =
    { token = token, busy = False, problem = Nothing, done = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Submitted ->
            ( { model | busy = True, problem = Nothing }, Account.confirm model.token Confirmed )

        Confirmed (Ok done) ->
            ( { model | busy = False, done = Just done }, Cmd.none )

        Confirmed (Err problem) ->
            ( { model | busy = False, problem = Just problem }, Cmd.none )


view : Model -> Html Msg
view model =
    main_ [ class "login" ]
        [ p [ class "wordmark" ] [ text "Folio" ]
        , case model.done of
            Just { name, address } ->
                Html.section [ class "card", attribute "role" "status" ]
                    [ h1 [] [ text "Address confirmed" ]
                    , p [] [ text (address ++ " now belongs to the account " ++ name ++ ". You can use it if you ever forget your password.") ]
                    ]

            Nothing ->
                form [ onSubmit Submitted ]
                    [ h1 [] [ text "Confirm your address" ]
                    , p [] [ text "This shows that the letter reached you." ]
                    , Field.trouble [] model.problem
                    , Field.submit model.busy "Confirm this address"
                    ]
        , p [ class "switch" ] [ a [ class "link", href Route.home ] [ text "Go to your documents" ] ]
        ]
