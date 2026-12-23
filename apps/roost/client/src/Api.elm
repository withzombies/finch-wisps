module Api exposing (Account, Problems, Room, closeRoom, me, openRoom, problemWith, room, rooms, signIn, signOut, signUp)

{-| What the server answers over HTTP. A refused form names every wrong field.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)


type alias Account =
    { name : String, shown : String }


type alias Room =
    { code : String, title : String, isOpen : Bool, isMine : Bool, people : Int }


type alias Problems =
    { status : Int

    -- What is wrong with the whole, or empty if it is only about fields.
    , about : String
    , fields : Dict String String
    }


problemWith : String -> Problems -> Maybe String
problemWith field problems =
    Dict.get field problems.fields


account : Decoder Account
account =
    Decode.map2 Account (Decode.field "name" Decode.string) (Decode.field "shown" Decode.string)


aRoom : Decoder Room
aRoom =
    Decode.map5 Room
        (Decode.field "code" Decode.string)
        (Decode.field "title" Decode.string)
        (Decode.field "isOpen" Decode.bool)
        (Decode.field "isMine" Decode.bool)
        (Decode.field "people" Decode.int)


me : (Result Problems Account -> msg) -> Cmd msg
me =
    ask "GET" "/api/me" Nothing account


signIn : { name : String, password : String } -> (Result Problems Account -> msg) -> Cmd msg
signIn { name, password } =
    ask "POST" "/api/session" (Just [ ( "name", Encode.string name ), ( "password", Encode.string password ) ]) account


signUp : { name : String, shown : String, password : String } -> (Result Problems Account -> msg) -> Cmd msg
signUp { name, shown, password } =
    ask "POST" "/api/accounts" (Just [ ( "name", Encode.string name ), ( "shown", Encode.string shown ), ( "password", Encode.string password ) ]) account


signOut : (Result Problems () -> msg) -> Cmd msg
signOut =
    ask "DELETE" "/api/session" Nothing nothing


rooms : (Result Problems (List Room) -> msg) -> Cmd msg
rooms =
    ask "GET" "/api/rooms" Nothing (Decode.list aRoom)


room : String -> (Result Problems Room -> msg) -> Cmd msg
room code =
    ask "GET" ("/api/rooms/" ++ code) Nothing aRoom


openRoom : { title : String, isOpen : Bool } -> (Result Problems Room -> msg) -> Cmd msg
openRoom { title, isOpen } =
    ask "POST" "/api/rooms" (Just [ ( "title", Encode.string title ), ( "isOpen", Encode.bool isOpen ) ]) aRoom


closeRoom : String -> (Result Problems () -> msg) -> Cmd msg
closeRoom code =
    ask "DELETE" ("/api/rooms/" ++ code) Nothing nothing


nothing : Decoder ()
nothing =
    Decode.succeed ()


ask : String -> String -> Maybe (List ( String, Value )) -> Decoder a -> (Result Problems a -> msg) -> Cmd msg
ask method url body decoder toMsg =
    Http.request
        { method = method
        , headers = []
        , url = url
        , body = Maybe.withDefault Http.emptyBody (Maybe.map (Encode.object >> Http.jsonBody) body)
        , expect = Http.expectStringResponse toMsg (answer decoder)
        , timeout = Just 15000
        , tracker = Nothing
        }


answer : Decoder a -> Http.Response String -> Result Problems a
answer decoder response =
    case response of
        Http.GoodStatus_ _ text ->
            Decode.decodeString decoder
                (if text == "" then
                    "null"

                 else
                    text
                )
                |> Result.mapError (\_ -> general 0 "The server gave an answer that makes no sense.")

        Http.BadStatus_ { statusCode } text ->
            Decode.decodeString (Decode.at [ "error", "fields" ] (Decode.list problem)) text
                |> Result.map (\fields -> Err { status = statusCode, about = "", fields = Dict.fromList (List.reverse fields) })
                |> Result.withDefault
                    (Err
                        (general statusCode
                            (if statusCode == 429 then
                                "Too many tries. Please wait a minute."

                             else
                                "That did not work. Please try again."
                            )
                        )
                    )

        _ ->
            Err (general 0 "The server cannot be reached.")


general : Int -> String -> Problems
general status about =
    { status = status, about = about, fields = Dict.empty }


problem : Decoder ( String, String )
problem =
    Decode.map2 Tuple.pair (Decode.field "field" Decode.string) (Decode.field "message" Decode.string)
