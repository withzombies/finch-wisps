module Meeting exposing (Model, Msg, init, subscriptions, title, update, view)

{-| One room, from looking at oneself before going in until one has left.
-}

import Api
import Form
import Html exposing (Html, a, button, div, form, h1, h2, input, label, li, main_, node, ol, option, p, section, select, span, text, ul)
import Html.Attributes as Attr exposing (attribute, class, classList, disabled, href, id, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Icon
import Json.Decode as Decode exposing (Value)
import Json.Encode as Encode
import Ports exposing (command)
import Protocol exposing (Choice, FromCall(..), Knock, ToPage(..))
import Room exposing (Room, Tile)


type alias Model =
    { room : Api.Room
    , link : String
    , wants : { microphone : Bool, camera : Bool }
    , has : { microphone : Bool, camera : Bool }
    , trouble : Maybe String
    , choices : List Choice
    , canShare : Bool
    , canFloat : Bool

    -- Until the browser has answered, nothing can be said about the devices.
    , isAsking : Bool
    , needsPress : Bool
    , isSharing : Bool

    -- What was asked for. The server may not have heard it when the line breaks.
    , wantsHand : Bool
    , place : Place
    , people : Room
    , isChatOpen : Bool
    , isMeasured : Bool
    , unread : Int
    , draft : String

    -- The tile whose menu is open.
    , menu : Maybe Int

    -- Something to say for once, until something else happens.
    , remark : String
    }


type Place
    = Outside { problem : String }
      -- In front of the door, until the host says yes.
    | Waiting
    | Inside Link
    | Gone


type Link
    = Opening
    | Open
    | Broken


type Msg
    = EnterPressed
    | LookPressed
    | Picked String String
    | TakePressed
    | MicrophonePressed
    | CameraPressed
    | SharePressed
    | HandPressed
    | ChatPressed
    | BitratesPressed
    | FloatPressed
    | DraftTyped String
    | WordsSent
    | CopyPressed
    | SoundPressed
    | LeavePressed
    | MenuPressed Int
    | MutePressed Int
    | RemovePressed Int
    | AdmitPressed Bool Int
    | Heard Value


subscriptions : Sub Msg
subscriptions =
    Ports.fromCall Heard


init : String -> Api.Room -> ( Model, Cmd Msg )
init origin room =
    ( { room = room
      , link = origin ++ "/m/" ++ room.code
      , wants = { microphone = True, camera = True }
      , has = { microphone = False, camera = False }
      , trouble = Nothing
      , choices = []
      , canShare = False
      , canFloat = False
      , isAsking = True
      , needsPress = False
      , isSharing = False
      , wantsHand = False
      , place = Outside { problem = "" }
      , people = Room.empty
      , isChatOpen = False
      , isMeasured = False
      , unread = 0
      , draft = ""
      , menu = Nothing
      , remark = ""
      }
    , command "preview" Encode.null
    )


{-| Also says that somebody is at the door, for a host who looks at another tab.
-}
title : Model -> String
title model =
    case List.length model.people.knocks of
        0 ->
            model.room.title ++ " – Roost"

        count ->
            "(" ++ String.fromInt count ++ " waiting) " ++ model.room.title ++ " – Roost"



-- What happens


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EnterPressed ->
            if model.place == Gone then
                ( { model | place = Outside { problem = "" }, isAsking = True, people = Room.empty, remark = "" }, Cmd.batch [ command "preview" Encode.null, focus ] )

            else
                ( { model | place = Inside Opening, people = Room.empty, isChatOpen = False, unread = 0, menu = Nothing, remark = "" }, Cmd.batch [ join model, focus ] )

        LookPressed ->
            ( { model | isAsking = True }, Cmd.batch [ command "preview" Encode.null, focus ] )

        TakePressed ->
            ( model, command "take" Encode.null )

        Picked kind which ->
            ( { model | isAsking = True }, command "preview" (Encode.object [ ( kind, Encode.string which ) ]) )

        MicrophonePressed ->
            setDevices (Protocol.microphone (not model.wants.microphone) model.wants) { model | remark = "" }

        CameraPressed ->
            setDevices (Protocol.camera (not model.wants.camera) model.wants) model

        SharePressed ->
            ( model, command "share" (Encode.bool (not model.isSharing)) )

        HandPressed ->
            ( { model | wantsHand = not model.wantsHand }, command "send" (Protocol.hand (not model.wantsHand)) )

        FloatPressed ->
            ( model, command "float" Encode.null )

        BitratesPressed ->
            ( { model | isMeasured = not model.isMeasured }, Cmd.none )

        ChatPressed ->
            ( { model | isChatOpen = not model.isChatOpen, unread = 0 }, command "bottom" (Encode.string "words") )

        DraftTyped draft ->
            ( { model | draft = draft }, Cmd.none )

        WordsSent ->
            if String.trim model.draft == "" || model.place /= Inside Open then
                ( model, Cmd.none )

            else
                ( { model | draft = "" }, command "send" (Protocol.say model.draft) )

        CopyPressed ->
            ( model, command "copy" (Encode.string model.link) )

        SoundPressed ->
            ( { model | needsPress = False }, command "allowSound" Encode.null )

        LeavePressed ->
            ( { model | place = Gone, has = { microphone = False, camera = False }, isSharing = False, wantsHand = False, remark = "" }, Cmd.batch [ command "leave" Encode.null, focus ] )

        MenuPressed id ->
            ( { model
                | menu =
                    if model.menu == Just id then
                        Nothing

                    else
                        Just id
              }
            , Cmd.none
            )

        MutePressed id ->
            ( { model | menu = Nothing }, command "send" (Protocol.mute id) )

        RemovePressed id ->
            ( { model | menu = Nothing }, command "send" (Protocol.remove id) )

        AdmitPressed isWelcome id ->
            ( model, command "send" (Protocol.admit isWelcome id) )

        Heard value ->
            case Decode.decodeValue Protocol.fromCall value of
                Ok news ->
                    heard news model

                Err _ ->
                    ( model, Cmd.none )


join : Model -> Cmd Msg
join model =
    let
        on =
            using model
    in
    command "join"
        (Encode.object
            [ ( "code", Encode.string model.room.code )
            , ( "microphone", Encode.bool on.microphone )
            , ( "camera", Encode.bool on.camera )
            ]
        )


{-| What is on: somebody has to want it, and the device has to be there.
-}
using : Model -> { microphone : Bool, camera : Bool }
using { wants, has } =
    { microphone = wants.microphone && has.microphone, camera = wants.camera && has.camera }


setDevices : { microphone : Bool, camera : Bool } -> Model -> ( Model, Cmd Msg )
setDevices wants model =
    let
        next =
            { model | wants = wants }
    in
    ( next
    , Cmd.batch
        [ command "microphone" (Encode.bool wants.microphone)
        , command "camera" (Encode.bool wants.camera)
        , command "send" (Protocol.devices (using next))
        ]
    )


heard : FromCall -> Model -> ( Model, Cmd Msg )
heard news model =
    case news of
        Devices { microphone, camera, why, choices, canShare } ->
            if model.place == Gone then
                ( model, Cmd.none )

            else
                setDevices model.wants { model | has = { microphone = microphone, camera = camera }, trouble = why
                        , choices = choices
                        , canShare = canShare
                        , isAsking = False

                        -- What is wrong now matters more than what was said before.
                        , remark =
                            if why == Nothing then
                                model.remark

                            else
                                ""
                    }

        CanFloat canFloat ->
            ( { model | canFloat = canFloat }, Cmd.none )

        Copied isDone ->
            ( { model
                | remark =
                    if isDone then
                        "The link is copied."

                    else
                        "Your browser does not let Roost copy. The link is " ++ model.link
              }
            , Cmd.none
            )

        Silent ->
            ( { model | needsPress = True }, Cmd.none )

        Sharing isSharing ->
            ( { model | isSharing = isSharing }, command "send" (Protocol.share isSharing) )

        Connected ->
            ( { model | place = Inside Open }, Cmd.none )

        Lost ->
            ( { model
                | place =
                    -- Whoever waits goes on waiting. The page knocks again by itself.
                    if model.place == Waiting then
                        Waiting

                    else
                        Inside Broken
              }
            , Cmd.none
            )

        FromServer (Refused reason) ->
            ( { model | place = Outside { problem = sentence reason }, isSharing = False, wantsHand = False, people = Room.empty, remark = "" }
            , Cmd.batch [ command "camera" (Encode.bool model.wants.camera), focus ]
            )

        FromServer Protocol.Waiting ->
            -- Whoever was inside before has been removed while the connection was broken.
            ( { model
                | place = Waiting
                , people = Room.empty
                , remark =
                    if model.place == Inside Broken && model.people /= Room.empty then
                        "The host has removed you from the room."

                    else
                        model.remark
              }
            , command "share" (Encode.bool False)
            )

        FromServer Muted ->
            setDevices (Protocol.microphone False model.wants) { model | remark = "The host has muted you. You can turn your microphone on again." }

        FromServer message ->
            let
                next =
                    { model | people = Room.hear message model.people }
            in
            case message of
                Said _ _ _ ->
                    ( { next
                        | unread =
                            if model.isChatOpen then
                                0

                            else
                                model.unread + 1
                      }
                    , command "bottom" (Encode.string "words")
                    )

                -- A device may have come or gone while the page was away.
                Welcome _ _ ->
                    ( { next
                        | place =
                            if model.place == Waiting then
                                Inside Opening

                            else
                                model.place
                        , remark =
                            if model.place == Waiting then
                                ""

                            else
                                model.remark
                      }
                    , Cmd.batch
                        [ if model.place == Waiting then
                            focus

                          else
                            Cmd.none
                        , if model.wantsHand then
                            command "send" (Protocol.hand True)

                          else
                            Cmd.none
                        , command "send" (Protocol.devices (using model)), command "send" (Protocol.share model.isSharing) ]
                    )

                Knocks knocks ->
                    ( next
                    , if List.length knocks > List.length model.people.knocks then
                        command "chime" Encode.null

                      else
                        Cmd.none
                    )

                _ ->
                    ( next, Cmd.none )


{-| Where the keyboard goes when one page replaces another. Otherwise it would start again
at the top, and a screen reader would say nothing.
-}
focus : Cmd msg
focus =
    command "focus" (Encode.string "place")


isMyHandUp : Room -> Bool
isMyHandUp room =
    List.any (\person -> person.id == room.me) (Room.hands room)


sentence : String -> String
sentence reason =
    String.toUpper (String.left 1 reason) ++ String.dropLeft 1 reason ++ "."



-- What is shown


view : Model -> Html Msg
view model =
    case model.place of
        Outside { problem } ->
            viewOutside model
                [ if problem == "You have signed out." then
                    a [ class "primary", href model.link ] [ text "Sign in" ]

                  else
                    button [ class "primary", disabled model.isAsking ] [ text "Join now" ]
                , Form.problem problem
                ]

        Waiting ->
            viewOutside model
                [ p [ attribute "role" "status" ] [ text model.remark ]
                , p [ class "waiting", attribute "role" "status" ] [ text "Your host has been asked to let you in. If nobody is there yet, just wait." ]
                , button [ class "secondary", type_ "button", onClick LeavePressed ] [ text "Do not wait" ]
                ]

        Inside link ->
            viewInside link model

        Gone ->
            main_ [ class "card", id "place", Attr.tabindex -1 ]
                [ h1 [] [ text "You left the room" ]
                , div [ class "row" ] [ button [ class "primary", onClick EnterPressed ] [ text "Join again" ], a [ class "secondary", href "/" ] [ text "Home" ] ]
                ]


viewOutside : Model -> List (Html Msg) -> Html Msg
viewOutside model below =
    main_ [ class "lobby", id "place", Attr.tabindex -1 ]
        [ div [ class "mirror" ]
            [ if (using model).camera then
                node "roost-video" [ attribute "place" "me", class "mine" ] []

              else
                p [ class "off" ] [ text (cameraText model) ]
            , div [ class "bar" ] [ microphoneButton model, cameraButton model ]
            ]
        , form [ class "card", onSubmit EnterPressed ]
            (h1 [] [ text model.room.title ]
                :: below
                ++ [ p [ class "quiet" ] [ text (adviceFor model) ]
                   , if model.trouble == Nothing || model.trouble == Just "insecure" || model.isAsking || model.place == Waiting then
                        text ""

                     else
                        div [ class "row" ] [ button [ class "secondary", type_ "button", onClick LookPressed ] [ text "Look for them again" ] ]
                   , viewChoices "video" "Camera" model
                   , viewChoices "audio" "Microphone" model
                   , div [ class "row" ] [ copyButton, a [ class "secondary", href "/" ] [ text "Home" ] ]
                   , copyRemark model
                   , p [ class "quiet" ] [ text "The server passes on sound and pictures and could see them. It keeps none of them." ]
                   ]
            )
        ]


{-| Only if there is something to choose. Once somebody waits or is inside, a change would
end the connection.
-}
viewChoices : String -> String -> Model -> Html Msg
viewChoices kind name model =
    case ( List.filter (\one -> one.kind == kind) model.choices, model.place ) of
        ( first :: second :: more, Outside _ ) ->
            div [ class "field" ]
                [ label [ Attr.for ("pick-" ++ kind) ] [ text name ]
                , select [ id ("pick-" ++ kind), onInput (Picked kind), value (List.filter .isUsed (first :: second :: more) |> List.map .id |> List.head |> Maybe.withDefault "") ]
                    (List.map (\one -> option [ value one.id, Attr.selected one.isUsed ] [ text one.name ]) (first :: second :: more))
                ]

        _ ->
            text ""


cameraText : Model -> String
cameraText model =
    if model.isAsking then
        "Your browser asks whether Roost may use your camera and microphone."

    else if model.has.camera then
        "Your camera is off."

    else
        "No camera."


adviceFor : Model -> String
adviceFor { trouble, has } =
    case trouble of
        Just "blocked" ->
            if has.microphone then
                "Your browser does not let Roost use your camera. You can allow it beside the address of this page, or in the settings of your computer. The others will hear you."

            else if has.camera then
                "Your browser does not let Roost use your microphone. You can allow it beside the address of this page, or in the settings of your computer. The others will see you."

            else
                "Your browser does not let Roost use your camera and microphone. You can allow it beside the address of this page. Until then you can join to watch and listen."

        Just why ->
            advice why

        Nothing ->
            ""


advice : String -> String
advice why =
    case why of

        "insecure" ->
            "Browsers give cameras only to pages with https. You can join to watch and listen."

        "missing" ->
            "A camera or microphone is missing, or another program uses it."

        "taken" ->
            "Your browser has turned off your camera and microphone here, probably because another page uses them."

        "resting" ->
            "Your camera is off while the small window is open, since this device cannot do both. The others still hear you while you are on this page."

        "asleep" ->
            "Your camera has not come back."

        "audio ended" ->
            "Your microphone is gone. Plug it in, then leave and join again."

        "video ended" ->
            "Your camera is gone. Plug it in, then leave and join again."

        _ ->
            ""


viewInside : Link -> Model -> Html Msg
viewInside link model =
    let
        { large, small } =
            Room.tiles model.people

        tile =
            viewTile { isHost = Room.isHost model.people, menu = model.menu, isAway = isAway, isMeasured = model.isMeasured }

        -- What is pressed now would reach nobody.
        isAway =
            link == Broken
    in
    div [ classList [ ( "room", True ), ( "talking", model.isChatOpen ) ] ]
        [ viewNotice link model
        , div [ class "corner" ] [ viewKnocks isAway model.people.knocks, viewHands model.people ]
        , p [ class "hidden", attribute "role" "status" ] [ text (String.join " " (List.map (\knock -> knock.name ++ " wants to come in.") model.people.knocks)) ]
        , main_ [ id "place", Attr.tabindex -1, attribute "aria-label" "The call", classList [ ( "stage", True ), ( "alone", large == Nothing ) ] ]
            [ case large of
                Just one ->
                    div [ class "large" ]
                        [ tile one
                        , if model.canFloat && one.place /= Nothing then
                            button [ class "round float", onClick FloatPressed, attribute "aria-label" "Small window", Attr.title "Keep this video in a small window" ] [ Icon.view "float" ]

                          else
                            text ""
                        ]

                Nothing ->
                    div [ class "large empty" ] [ p [] [ text "Nobody else is here yet. Send them the link." ], copyButton ]
            , ul [ class "small", attribute "aria-label" "People" ] (List.map (\one -> li [] [ tile one ]) small)
            ]
        , if model.isChatOpen then
            viewChat model

          else
            text ""
        , div [ class "bar" ]
            [ microphoneButton model
            , cameraButton model
            , toggle { icon = "screen", name = "Show your screen", isOn = model.isSharing, isWarning = False, isDisabled = not model.canShare } SharePressed
            , toggle { icon = "hand", name = "Raise your hand", isOn = isMyHandUp model.people, isWarning = False, isDisabled = isAway } HandPressed
            , toggle { icon = "bitrates", name = "Bitrates", isOn = model.isMeasured, isWarning = False, isDisabled = False } BitratesPressed
            , div [ class "with-count" ]
                [ toggle { icon = "chat", name = "Messages", isOn = model.isChatOpen, isWarning = False, isDisabled = False } ChatPressed
                , if model.unread > 0 then
                    span [ class "count" ] [ text (String.fromInt model.unread), span [ class "hidden" ] [ text " new messages" ] ]

                  else
                    text ""
                ]
            , button [ class "round leave", onClick LeavePressed, attribute "aria-label" "Leave the room", Attr.title "Leave the room" ] [ Icon.view "leave" ]
            ]
        ]


viewNotice : Link -> Model -> Html Msg
viewNotice link model =
    div [ class "notice", attribute "role" "status" ]
        [ case link of
            Opening ->
                text "Connecting …"

            Broken ->
                text "The connection was lost. Trying again …"

            Open ->
                if model.needsPress then
                    button [ class "secondary", onClick SoundPressed ] [ text "Your browser holds back the sound. Press here to hear the others." ]

                else if model.remark /= "" then
                    text model.remark

                else if model.trouble == Just "taken" || model.trouble == Just "asleep" then
                    span [] [ text (adviceFor model ++ " "), button [ class "secondary", onClick TakePressed ] [ text "Use them here" ] ]

                else
                    text (adviceFor model)
        ]


viewKnocks : Bool -> List Knock -> Html Msg
viewKnocks isAway knocks =
    if List.isEmpty knocks then
        text ""

    else
        ul [ class "knocks", attribute "aria-label" "People who want to come in" ]
            (List.map
                (\knock ->
                    li []
                        [ span [] [ text knock.name, span [ class "quiet" ] [ text (" (" ++ knock.login ++ ")") ], text " wants to come in" ]
                        , button [ class "primary", onClick (AdmitPressed True knock.id), disabled isAway, attribute "aria-label" ("Let in " ++ knock.name) ] [ text "Let in" ]
                        , button [ class "secondary", onClick (AdmitPressed False knock.id), disabled isAway, attribute "aria-label" ("Refuse " ++ knock.name) ] [ text "Refuse" ]
                        ]
                )
                knocks
            )


viewTile : { isHost : Bool, menu : Maybe Int, isAway : Bool, isMeasured : Bool } -> Tile -> Html Msg
viewTile { isHost, menu, isAway, isMeasured } tile =
    div [ classList [ ( "tile", True ), ( "speaking", tile.isSpeaking ), ( "mine", tile.isMe ), ( "sharing", tile.person.isSharing && not tile.isMe ) ], attribute "data-person" (String.fromInt tile.person.id) ]
        [ case tile.place of
            Just place ->
                node "roost-video"
                    (attribute "place" place
                        :: (if isMeasured then
                                [ attribute "measured" "" ]

                            else
                                []
                           )
                    )
                    []

            Nothing ->
                div [ class ("initials tint-" ++ String.fromInt (modBy 6 tile.person.id)), attribute "aria-hidden" "true" ] [ text (initials tile.person.name) ]
        , p [ class "name" ]
            [ if tile.person.microphone then
                text ""

              else
                span [ class "muted" ] [ Icon.view "microphone-off", span [ class "hidden" ] [ text "muted: " ] ]
            , span []
                [ text
                    (if tile.isMe then
                        tile.person.name ++ " (you)"

                     else
                        tile.person.name
                    )
                ]
            , if tile.isSpeaking then
                span [ class "hidden" ] [ text ", speaking" ]

              else
                text ""
            , if tile.person.isSharing then
                span [ class "hidden" ] [ text ", shows a screen" ]

              else
                text ""
            ]
        , if isHost && not tile.isMe && not tile.person.isHost then
            viewMenu isAway (menu == Just tile.person.id) tile.person

          else
            text ""
        ]


viewMenu : Bool -> Bool -> Protocol.Person -> Html Msg
viewMenu isAway isOpen person =
    div [ classList [ ( "menu", True ), ( "open", isOpen ) ] ]
        [ button [ class "round", onClick (MenuPressed person.id), attribute "aria-label" ("More about " ++ person.name), attribute "aria-expanded" (if isOpen then "true" else "false") ] [ Icon.view "more" ]
        , if isOpen then
            div [ class "choices" ]
                [ button [ onClick (MutePressed person.id), disabled (isAway || not person.microphone) ] [ text "Mute" ]
                , button [ onClick (RemovePressed person.id), disabled isAway ] [ text "Remove" ]
                ]

          else
            text ""
        ]


initials : String -> String
initials name =
    String.words name |> List.map (String.left 1) |> List.take 2 |> String.concat |> String.toUpper


viewHands : Room -> Html msg
viewHands room =
    case Room.hands room of
        [] ->
            text ""

        people ->
            ol [ class "hands", attribute "aria-label" "Raised hands" ] (List.map (\person -> li [] [ Icon.view "hand", text person.name ]) people)


viewChat : Model -> Html Msg
viewChat model =
    section [ class "chat", attribute "aria-label" "Messages" ]
        [ div [ class "row" ] [ h2 [] [ text "Messages" ], button [ class "round plain", onClick ChatPressed, attribute "aria-label" "Close messages" ] [ Icon.view "close" ] ]
        , ol [ id "words", attribute "aria-live" "polite" ]
            (if List.isEmpty model.people.words then
                [ li [ class "quiet" ] [ text "Only those who are here now get a message. Nothing is kept." ] ]

             else
                List.map (\words -> li [ classList [ ( "own", words.isMine ) ] ] [ span [ class "author" ] [ text words.name ], text words.text ]) model.people.words
            )
        , form [ class "row", onSubmit WordsSent ]
            [ input [ value model.draft, onInput DraftTyped, Attr.placeholder "Write to everybody", attribute "aria-label" "Message", Attr.maxlength 1000, Attr.autocomplete False ] []
            , button [ class "primary" ] [ text "Send" ]
            ]
        ]


microphoneButton : Model -> Html Msg
microphoneButton model =
    device "microphone" "Microphone" (using model).microphone model.has.microphone MicrophonePressed


cameraButton : Model -> Html Msg
cameraButton model =
    device "camera" "Camera" (using model).camera model.has.camera CameraPressed


device : String -> String -> Bool -> Bool -> Msg -> Html Msg
device icon name isOn isThere =
    toggle
        { icon =
            if isOn then
                icon

            else
                icon ++ "-off"
        , name = name
        , isOn = isOn
        , isWarning = not isOn
        , isDisabled = not isThere
        }


toggle : { icon : String, name : String, isOn : Bool, isWarning : Bool, isDisabled : Bool } -> Msg -> Html Msg
toggle { icon, name, isOn, isWarning, isDisabled } msg =
    button
        [ type_ "button"
        , classList [ ( "round", True ), ( "on", isOn && not isWarning ), ( "warning", isWarning ) ]
        , onClick msg
        , disabled isDisabled
        , attribute "aria-label" name
        , attribute "aria-pressed"
            (if isOn then
                "true"

             else
                "false"
            )
        , Attr.title name
        ]
        [ Icon.view icon ]


copyButton : Html Msg
copyButton =
    button [ type_ "button", class "secondary", onClick CopyPressed ] [ Icon.view "copy", text "Copy the link" ]


copyRemark : Model -> Html Msg
copyRemark model =
    p [ class "quiet", attribute "role" "status" ]
        [ text
            (case model.place of
                Outside _ ->
                    model.remark

                _ ->
                    ""
            )
        ]
