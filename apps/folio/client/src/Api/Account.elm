module Api.Account exposing (Account, Invitation, Offer, accept, account, changePassword, confirm, forgot, invitations, invite, look, rename, reset, setEmail, signOutOthers, withdraw)

{-| Requests about one's own account and about links that came by mail, as in
src/web/account\_api.finch. A token travels in the body and never in an address.
-}

import Access exposing (Person, Role, encodeRole, personDecoder, roleDecoder)
import Api exposing (Reply)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)


type alias Account =
    { person : Person, email : Maybe String, pending : Maybe String, former : List String }


{-| What a link offers to whoever holds it.
-}
type alias Offer =
    { document : String, title : String, from : String, role : Role }


type alias Invitation =
    { id : String, address : String, role : Role, sent : Int }


account : Reply Account msg -> Cmd msg
account =
    Api.get "/api/account" accountDecoder


rename : { name : String, display : String } -> Reply Account msg -> Cmd msg
rename form =
    Api.send "PUT" "/api/account" (strings [ ( "name", form.name ), ( "display", form.display ) ]) accountDecoder


{-| An empty address removes the one there is.
-}
setEmail : { address : String, password : String } -> Reply Account msg -> Cmd msg
setEmail form =
    Api.send "POST" "/api/account/email" (strings [ ( "address", form.address ), ( "password", form.password ) ]) accountDecoder


changePassword : { current : String, password : String } -> Reply Person msg -> Cmd msg
changePassword form =
    Api.send "POST" "/api/account/password" (strings [ ( "current", form.current ), ( "password", form.password ) ]) personDecoder


signOutOthers : Reply Person msg -> Cmd msg
signOutOthers =
    Api.send "POST" "/api/account/sign-out-others" (Encode.object []) personDecoder


{-| Answers with the account's name and the address that is now confirmed.
-}
confirm : String -> Reply { name : String, address : String } msg -> Cmd msg
confirm token =
    Api.send "POST"
        "/api/email/confirm"
        (strings [ ( "token", token ) ])
        (Decode.map2 (\name address -> { name = name, address = address })
            (Decode.field "name" Decode.string)
            (Decode.field "address" Decode.string)
        )


{-| The answer is the same whether or not an account has the address.
-}
forgot : String -> Reply () msg -> Cmd msg
forgot address =
    Api.send "POST" "/api/password/forgot" (strings [ ( "address", address ) ]) (Decode.succeed ())


{-| Answers with the name to sign in with.
-}
reset : { token : String, password : String } -> Reply String msg -> Cmd msg
reset form =
    Api.send "POST" "/api/password/reset" (strings [ ( "token", form.token ), ( "password", form.password ) ]) (Decode.field "name" Decode.string)


look : String -> Reply Offer msg -> Cmd msg
look token =
    Api.send "POST" "/api/invitations/look" (strings [ ( "token", token ) ]) offerDecoder


accept : String -> Reply Offer msg -> Cmd msg
accept token =
    Api.send "POST" "/api/invitations/accept" (strings [ ( "token", token ) ]) offerDecoder


invitations : String -> Reply (List Invitation) msg -> Cmd msg
invitations document =
    Api.get (place document) invitationsDecoder


invite : String -> String -> Role -> Reply (List Invitation) msg -> Cmd msg
invite document address role =
    Api.send "POST"
        (place document)
        (Encode.object [ ( "address", Encode.string address ), ( "role", encodeRole role ) ])
        invitationsDecoder


withdraw : String -> String -> Reply (List Invitation) msg -> Cmd msg
withdraw document id =
    Api.send "DELETE" (place document ++ "/" ++ id) (Encode.object []) invitationsDecoder


place : String -> String
place document =
    "/api/documents/" ++ document ++ "/invitations"


strings : List ( String, String ) -> Value
strings fields =
    Encode.object (List.map (Tuple.mapSecond Encode.string) fields)


accountDecoder : Decoder Account
accountDecoder =
    Decode.map4 Account
        (Decode.field "person" personDecoder)
        (Decode.field "email" (Decode.nullable Decode.string))
        (Decode.field "pending" (Decode.nullable Decode.string))
        (Decode.field "former" (Decode.list Decode.string))


offerDecoder : Decoder Offer
offerDecoder =
    Decode.map4 Offer
        (Decode.field "document" Decode.string)
        (Decode.field "title" Decode.string)
        (Decode.field "from" Decode.string)
        (Decode.field "role" roleDecoder)


invitationsDecoder : Decoder (List Invitation)
invitationsDecoder =
    Decode.list
        (Decode.map4 Invitation
            (Decode.field "id" Decode.string)
            (Decode.field "address" Decode.string)
            (Decode.field "role" roleDecoder)
            (Decode.field "sent" Decode.int)
        )
