module Api exposing (Event, Listing, Member, Problem, Reply, Revision, Sharing, activity, createDocument, documents, get, isSignedOut, me, revision, revisions, send, setLink, share, sharing, signIn, signOut, signUp)

{-| Requests to the server for everything but live editing, as in src/api.finch.
-}

import Access exposing (Person, Role, encodeRole, personDecoder, roleDecoder)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Restore


{-| `status` is 0 when the server could not be reached. `reason` is fit to show.
-}
type alias Problem =
    { status : Int, reason : String }


type alias Listing =
    { id : String, title : String, owner : String, role : Role, changed : Int }


type alias Member =
    { person : Person, role : Role }


type alias Sharing =
    { role : Role, link : Maybe Role, members : List Member }


type alias Revision =
    { position : Int, began : Int, ended : Int, people : List Person }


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


revisions : String -> Reply (List Revision) msg -> Cmd msg
revisions id =
    get (document id "revisions")
        (Decode.list
            (Decode.map4 Revision
                (Decode.field "position" Decode.int)
                (Decode.field "began" Decode.int)
                (Decode.field "ended" Decode.int)
                (Decode.field "people" (Decode.list personDecoder))
            )
        )


revision : String -> Int -> Reply Restore.Revision msg -> Cmd msg
revision id position =
    get (document id "revisions/" ++ String.fromInt position)
        (Decode.map3 Restore.Revision
            (Decode.field "runs"
                (Decode.list
                    (Decode.map2 (\text attributes -> { text = text, attributes = attributes })
                        (Decode.field "text" Decode.string)
                        (Decode.field "attributes" (Decode.dict Decode.string))
                    )
                )
            )
            (Decode.field "ending" (Decode.dict Decode.string))
            (Decode.field "gone" (Decode.list Decode.string))
        )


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
                |> Result.mapError (\_ -> { status = 500, reason = "The server sent something this page cannot read. Reload to get the latest version." })

        Http.BadStatus_ meta body ->
            Err
                { status = meta.statusCode
                , reason =
                    Decode.decodeString (Decode.at [ "error", "reason" ] Decode.string) body
                        |> Result.withDefault "Something went wrong. Try again."
                        |> sentence
                }

        _ ->
            Err { status = 0, reason = "Cannot reach the server. Check your connection and try again." }


sentence : String -> String
sentence text =
    String.toUpper (String.left 1 text)
        ++ String.dropLeft 1 text
        ++ (if String.endsWith "." text then
                ""

            else
                "."
           )
