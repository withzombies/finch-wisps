module Api exposing (Event, Listing, Member, Problem, Reply, Sharing, activity, compare, createDocument, documents, get, isSignedOut, me, moments, refusal, send, setLink, share, sharing, signIn, signOut, signUp, steps)

{-| Requests to the server for everything but live editing, as in src/web/api.finch.
-}

import Access exposing (Person, Role, encodeRole, personDecoder, roleDecoder)
import Dict
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Operation exposing (Version)
import Past exposing (Comparison, Moment)


{-| `status` is 0 when the server could not be reached. `reason` is fit to show.
If some fields of a form are to blame, `fields` has their names with what is
wrong, such as "is required".
-}
type alias Problem =
    { status : Int, reason : String, fields : List ( String, String ) }


type alias Listing =
    { id : String, title : String, owner : String, role : Role, changed : Int }


type alias Member =
    { person : Person, role : Role }


type alias Sharing =
    { role : Role, link : Maybe Role, members : List Member }


type alias Event =
    { person : Person, kind : String, detail : String, at : Int }


isSignedOut : Problem -> Bool
isSignedOut problem =
    problem.status == 401


type alias Reply value msg =
    Result Problem value -> msg


me : Reply Person msg -> Cmd msg
me =
    get "/api/me" personDecoder


signIn : { name : String, password : String } -> Reply Person msg -> Cmd msg
signIn form =
    send "POST"
        "/api/login"
        (Encode.object [ ( "name", Encode.string form.name ), ( "password", Encode.string form.password ) ])
        personDecoder


signUp : { name : String, display : String, password : String, email : String } -> Reply Person msg -> Cmd msg
signUp form =
    send "POST"
        "/api/signup"
        (Encode.object
            [ ( "name", Encode.string form.name )
            , ( "display", Encode.string form.display )
            , ( "password", Encode.string form.password )
            , ( "email", Encode.string form.email )
            ]
        )
        personDecoder


signOut : Reply () msg -> Cmd msg
signOut =
    send "POST" "/api/logout" (Encode.object []) (Decode.succeed ())


documents : Reply (List Listing) msg -> Cmd msg
documents =
    get "/api/documents"
        (Decode.list
            (Decode.map5 Listing
                (Decode.field "id" Decode.string)
                (Decode.field "title" Decode.string)
                (Decode.field "owner" Decode.string)
                (Decode.field "role" roleDecoder)
                (Decode.field "changed" Decode.int)
            )
        )


{-| Answers with the new document's id.
-}
createDocument : String -> Reply String msg -> Cmd msg
createDocument title =
    send "POST" "/api/documents" (Encode.object [ ( "title", Encode.string title ) ]) (Decode.field "id" Decode.string)


sharing : String -> Reply Sharing msg -> Cmd msg
sharing id =
    get (document id "sharing") sharingDecoder


{-| Give someone a role by their account name, or remove them.
-}
share : String -> String -> Maybe Role -> Reply Sharing msg -> Cmd msg
share id name role =
    send "PUT"
        (document id "sharing")
        (Encode.object [ ( "name", Encode.string name ), ( "role", optionalRole role ) ])
        sharingDecoder


setLink : String -> Maybe Role -> Reply Sharing msg -> Cmd msg
setLink id role =
    send "PUT" (document id "link") (Encode.object [ ( "role", optionalRole role ) ]) sharingDecoder


{-| Every version worth offering, oldest first.
-}
moments : String -> Reply (List Moment) msg -> Cmd msg
moments id =
    get (document id "versions") (Past.momentsDecoder Dict.empty)


{-| What happened between two versions, in finer steps.
-}
steps : String -> { base : Version, version : Version } -> Reply (List Moment) msg -> Cmd msg
steps id { base, version } =
    send "POST"
        (document id "versions/steps")
        (Encode.object [ ( "version", Past.encodeVersion version ), ( "base", Past.encodeVersion base ) ])
        (Past.momentsDecoder base)


compare : String -> { base : Maybe Version, version : Version } -> Reply Comparison msg -> Cmd msg
compare id { base, version } =
    send "POST"
        (document id "versions/view")
        (Encode.object
            [ ( "version", Past.encodeVersion version )
            , ( "base", Maybe.withDefault Encode.null (Maybe.map Past.encodeVersion base) )
            ]
        )
        Past.comparisonDecoder


activity : String -> Reply (List Event) msg -> Cmd msg
activity id =
    get (document id "activity")
        (Decode.list
            (Decode.map4 Event
                (Decode.field "person" personDecoder)
                (Decode.field "kind" Decode.string)
                (Decode.field "detail" Decode.string)
                (Decode.field "at" Decode.int)
            )
        )


document : String -> String -> String
document id rest =
    "/api/documents/" ++ id ++ "/" ++ rest


optionalRole : Maybe Role -> Value
optionalRole role =
    Maybe.withDefault Encode.null (Maybe.map encodeRole role)


sharingDecoder : Decoder Sharing
sharingDecoder =
    Decode.map3 Sharing
        (Decode.field "role" roleDecoder)
        (Decode.field "link" (Decode.nullable roleDecoder))
        (Decode.field "members"
            (Decode.list (Decode.map2 Member (Decode.field "person" personDecoder) (Decode.field "role" roleDecoder)))
        )


get : String -> Decoder a -> Reply a msg -> Cmd msg
get url decoder reply =
    Http.request
        { method = "GET"
        , headers = [ Http.header "Accept" "application/json" ]
        , url = url
        , body = Http.emptyBody
        , expect = Http.expectStringResponse reply (answer decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


send : String -> String -> Value -> Decoder a -> Reply a msg -> Cmd msg
send method url body decoder reply =
    Http.request
        { method = method
        , headers = [ Http.header "Accept" "application/json" ]
        , url = url
        , body = Http.jsonBody body
        , expect = Http.expectStringResponse reply (answer decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


answer : Decoder a -> Http.Response String -> Result Problem a
answer decoder response =
    case response of
        Http.GoodStatus_ _ body ->
            Decode.decodeString decoder
                (if body == "" then
                    "null"

                 else
                    body
                )
                |> Result.mapError (\_ -> { status = 500, reason = "The server sent something this page cannot read. Reload to get the latest version.", fields = [] })

        Http.BadStatus_ meta body ->
            Err (refusal meta.statusCode body)

        _ ->
            Err { status = 0, reason = "Cannot reach the server. Check your connection and try again.", fields = [] }


{-| What an answer with an error says. A 422 has no reason of its own that is worth
showing, so a page without the fields it names shows them all in one.
-}
refusal : Int -> String -> Problem
refusal status body =
    let
        read path decoder default =
            Decode.decodeString (Decode.at [ "error", path ] decoder) body |> Result.withDefault default

        fields =
            read "fields" (Decode.list (Decode.map2 Tuple.pair (Decode.field "field" Decode.string) (Decode.field "message" Decode.string))) []
    in
    { status = status
    , fields = fields
    , reason =
        if status == 422 && not (List.isEmpty fields) then
            String.join " " (List.map (\( name, message ) -> sentence (name ++ " " ++ message)) fields)

        else
            sentence (read "reason" Decode.string "Something went wrong. Try again.")
    }


sentence : String -> String
sentence text =
    String.toUpper (String.left 1 text)
        ++ String.dropLeft 1 text
        ++ (if String.endsWith "." text then
                ""

            else
                "."
           )
