module Home exposing (Model, Msg, codeIn, init, update, view)

{-| One's own rooms, a new one, and joining somebody else's.
-}

import Api exposing (Account, Problems, Room)
import Browser.Navigation as Nav
import Form
import Html exposing (Html, a, button, div, form, h1, h2, input, label, li, main_, p, section, span, text, ul)
import Html.Attributes as Attr exposing (attribute, class, disabled, href, id, value)
import Html.Events exposing (onClick, onInput, onSubmit)


type alias Model =
    { rooms : Maybe (List Room)
    , title : String
    , isOpen : Bool
    , code : String
    , codeProblem : String
    , isBusy : Bool
    , problems : Maybe Problems

    -- The room about which the question stands whether to close it.
    , closing : Maybe String
    }


type Msg
    = Listed (Result Problems (List Room))
    | TitleTyped String
    | OpenPressed Bool
    | RoomWanted
    | RoomMade (Result Problems Room)
    | CodeTyped String
    | CodeGiven
    | CloseAsked (Maybe String)
    | CloseMeant String
    | Closed (Result Problems ())


init : ( Model, Cmd Msg )
init =
    ( { rooms = Nothing, title = "", isOpen = False, code = "", codeProblem = "", isBusy = False, problems = Nothing, closing = Nothing }, Api.rooms Listed )


update : Nav.Key -> Msg -> Model -> ( Model, Cmd Msg )
update key msg model =
    case msg of
        Listed (Ok rooms) ->
            ( { model | rooms = Just rooms }, Cmd.none )

        Listed (Err problems) ->
            ( { model | problems = Just problems }, Cmd.none )

        TitleTyped title ->
            ( { model | title = title }, Cmd.none )

        OpenPressed isOpen ->
            ( { model | isOpen = isOpen }, Cmd.none )

        RoomWanted ->
            ( { model | isBusy = True, problems = Nothing }, Api.openRoom { title = model.title, isOpen = model.isOpen } RoomMade )

        RoomMade (Ok room) ->
            ( model, Nav.pushUrl key ("/m/" ++ room.code) )

        RoomMade (Err problems) ->
            ( { model | isBusy = False, problems = Just problems }, Cmd.none )

        CodeTyped code ->
            ( { model | code = code, codeProblem = "" }, Cmd.none )

        CodeGiven ->
            case codeIn model.code of
                Just code ->
                    ( model, Nav.pushUrl key ("/m/" ++ code) )

                Nothing ->
                    ( { model | codeProblem = "That is not a link or code of a room. A code looks like abc-defg-hij." }, Cmd.none )

        CloseAsked which ->
            ( { model | closing = which }, Cmd.none )

        CloseMeant code ->
            ( { model | closing = Nothing }, Api.closeRoom code Closed )

        Closed (Ok _) ->
            ( model, Api.rooms Listed )

        Closed (Err problems) ->
            ( { model | problems = Just problems }, Cmd.none )


{-| The code in a link or in what somebody typed.
-}
codeIn : String -> Maybe String
codeIn typed =
    let
        last =
            String.split "/" (String.trim typed) |> List.reverse |> List.head |> Maybe.withDefault "" |> String.toLower
    in
    if List.map String.length (String.split "-" last) == [ 3, 4, 3 ] && String.all (\c -> (c >= 'a' && c <= 'z') || c == '-') last then
        Just last

    else
        Nothing


view : Account -> Model -> Html Msg
view account model =
    main_ [ class "card wide" ]
        [ h1 [] [ text ("Hello, " ++ account.shown) ]
        , form [ onSubmit RoomWanted ]
            [ Form.text { id = "title", label = "Open a new room", kind = "text", complete = "off", hint = "What is it for?", value = model.title, problem = Maybe.andThen (Api.problemWith "title") model.problems, onInput = TitleTyped }
            , Form.checkbox { id = "is-open", label = "Let in everybody who has the link and an account", isOn = model.isOpen, onCheck = OpenPressed }
            , button [ class "primary", disabled model.isBusy ] [ text "Open the room" ]
            , Form.problem (Maybe.withDefault "" (Maybe.map .about model.problems))
            ]
        , form [ onSubmit CodeGiven ]
            [ label [ Attr.for "code" ] [ text "Or join one" ]
            , div [ class "row" ]
                [ input [ id "code", value model.code, onInput CodeTyped, Attr.placeholder "Link or code", attribute "autocomplete" "off" ] []
                , button [ class "secondary" ] [ text "Join" ]
                ]
            , Form.problem model.codeProblem
            ]
        , case model.rooms of
            Just [] ->
                text ""

            Just rooms ->
                section [] [ h2 [] [ text "Your rooms" ], ul [ class "rooms" ] (List.map (viewRoom model.closing) rooms) ]

            Nothing ->
                text ""
        ]


viewRoom : Maybe String -> Room -> Html Msg
viewRoom closing room =
    li []
        (if closing == Just room.code then
            [ p [] [ text ("Close “" ++ room.title ++ "”? Its link will stop working.") ]
            , button [ class "danger", onClick (CloseMeant room.code) ] [ text "Close it" ]
            , button [ class "secondary", onClick (CloseAsked Nothing) ] [ text "Keep it" ]
            ]

         else
            [ a [ href ("/m/" ++ room.code) ]
                [ span [ class "title" ] [ text room.title ]
                , span [ class "quiet" ]
                    [ text
                        (if room.people > 0 then
                            String.fromInt room.people ++ " inside now"

                         else
                            room.code
                        )
                    ]
                ]
            , button [ class "secondary", onClick (CloseAsked (Just room.code)), attribute "aria-label" ("Close " ++ room.title) ] [ text "Close" ]
            ]
        )
