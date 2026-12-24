module Protocol exposing (Choice, FromCall(..), Knock, Person, ToPage(..), admit, camera, devices, fromCall, hand, microphone, mute, remove, say, share)

{-| What the call tells the page, and what the page says to the server. The server's
side is in src/live/messages.finch.
-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)


type alias Person =
    { id : Int, name : String, microphone : Bool, camera : Bool, isHost : Bool, isSharing : Bool, hand : Maybe Int }


{-| Somebody who waits to be let in.
-}
type alias Knock =
    { id : Int, name : String, login : String }


type ToPage
    = Waiting
    | Welcome Int (List Person)
    | Came Person
    | Left Int
    | Large (Maybe Int)
    | Shows Int (Maybe Int)
    | Speaking Int Bool
    | Said Int String String
    | Knocks (List Knock)
    | Muted
    | Refused String


{-| A camera ("video") or microphone ("audio") that one may use.
-}
type alias Choice =
    { kind : String, id : String, name : String, isUsed : Bool }


type FromCall
    = FromServer ToPage
      -- Which devices there are, and why one is missing.
    | Devices { microphone : Bool, camera : Bool, why : Maybe String, choices : List Choice, canShare : Bool }
      -- Whether a video that has just begun could stay in a small window.
    | CanFloat Bool
    | Copied Bool
    | Connected
    | Lost
      -- The browser plays no sound before somebody presses something.
    | Silent
      -- Whether the page now sends its screen.
    | Sharing Bool


fromCall : Decoder FromCall
fromCall =
    Decode.oneOf
        [ Decode.field "message" (Decode.map FromServer toPage)
        , Decode.field "devices"
            (Decode.map5 (\m c w all s -> Devices { microphone = m, camera = c, why = w, choices = all, canShare = s })
                (Decode.field "microphone" Decode.bool)
                (Decode.field "camera" Decode.bool)
                (Decode.field "why" (Decode.nullable Decode.string))
                (Decode.field "choices" (Decode.list choice))
                (Decode.field "canShare" Decode.bool)
            )
        , Decode.field "canFloat" (Decode.map CanFloat Decode.bool)
        , Decode.field "copied" (Decode.map Copied Decode.bool)
        , Decode.field "connected" (Decode.succeed Connected)
        , Decode.field "lost" (Decode.succeed Lost)
        , Decode.field "silent" (Decode.succeed Silent)
        , Decode.field "sharing" (Decode.map Sharing Decode.bool)
        ]


choice : Decoder Choice
choice =
    Decode.map4 Choice (Decode.field "kind" Decode.string) (Decode.field "id" Decode.string) (Decode.field "name" Decode.string) (Decode.field "isUsed" Decode.bool)


toPage : Decoder ToPage
toPage =
    let
        id =
            Decode.field "id" Decode.int

        -- Missing and null mean the same.
        maybe name decoder =
            Decode.maybe (Decode.field name decoder)
    in
    Decode.field "case" Decode.string
        |> Decode.andThen
            (\name ->
                let
                    data =
                        Decode.field "data"
                in
                    case name of
                        "waiting" ->
                            Decode.succeed Waiting

                        "muted" ->
                            Decode.succeed Muted

                        "knocks" ->
                            data (Decode.map Knocks (Decode.field "people" (Decode.list (Decode.map3 Knock id (Decode.field "name" Decode.string) (Decode.field "login" Decode.string)))))

                        "welcome" ->
                            data (Decode.map2 Welcome (Decode.field "you" Decode.int) (Decode.field "people" (Decode.list person)))

                        "person" ->
                            data (Decode.map Came (Decode.field "person" person))

                        "left" ->
                            data (Decode.map Left id)

                        "large" ->
                            data (Decode.map Large (maybe "id" Decode.int))

                        "shows" ->
                            data (Decode.map2 Shows (Decode.field "place" Decode.int) (maybe "id" Decode.int))

                        "speaking" ->
                            data (Decode.map2 Speaking id (Decode.field "isSpeaking" Decode.bool))

                        "said" ->
                            data (Decode.map3 Said id (Decode.field "name" Decode.string) (Decode.field "text" Decode.string))

                        "refused" ->
                            data (Decode.map Refused (Decode.field "reason" Decode.string))

                        _ ->
                            Decode.fail ("unknown message " ++ name)
            )


person : Decoder Person
person =
    Decode.map7 Person
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "microphone" Decode.bool)
        (Decode.field "camera" Decode.bool)
        (Decode.field "isHost" Decode.bool)
        (Decode.field "isSharing" Decode.bool)
        (Decode.maybe (Decode.field "hand" Decode.int))


type alias DeviceState =
    { microphone : Bool, camera : Bool }


devices : DeviceState -> Value
devices state =
    message "devices" [ ( "microphone", Encode.bool state.microphone ), ( "camera", Encode.bool state.camera ) ]


microphone : Bool -> DeviceState -> DeviceState
microphone isOn state =
    { state | microphone = isOn }


camera : Bool -> DeviceState -> DeviceState
camera isOn state =
    { state | camera = isOn }


hand : Bool -> Value
hand isUp =
    message "hand" [ ( "isUp", Encode.bool isUp ) ]


share : Bool -> Value
share isOn =
    message "share" [ ( "isOn", Encode.bool isOn ) ]


admit : Bool -> Int -> Value
admit isWelcome id =
    message "admit" [ ( "id", Encode.int id ), ( "isWelcome", Encode.bool isWelcome ) ]


mute : Int -> Value
mute id =
    message "mute" [ ( "id", Encode.int id ) ]


remove : Int -> Value
remove id =
    message "remove" [ ( "id", Encode.int id ) ]


say : String -> Value
say text =
    message "say" [ ( "text", Encode.string text ) ]


message : String -> List ( String, Value ) -> Value
message name fields =
    Encode.object [ ( "case", Encode.string name ), ( "data", Encode.object fields ) ]
