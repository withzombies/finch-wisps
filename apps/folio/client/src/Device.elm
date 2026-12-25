port module Device exposing (Event(..), Recalled, dropCopy, dropDocument, dropLeftovers, dropSite, events, keep, library, replaced, signedIn, signedOut, unsent)

{-| What this browser keeps so that work survives a closed page or a lost
connection. The other half is client/device.
-}

import Access exposing (Person, Role)
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Operation exposing (Operation)
import Protocol exposing (Identity)


port toDevice : Value -> Cmd msg


port deviceEvents : (Value -> msg) -> Sub msg


{-| A document as it was last seen here, with everything not yet sent. Without
an identity it can only be read.
-}
type alias Recalled =
    { identity : Maybe Identity, role : Role, people : Dict String Person, title : String, operations : List Operation }


type Event
    = Stored String Int
    | GotRecalled Recalled
    | Beginning (List Operation)
    | Leftover { reason : String, operations : List Operation, edits : List Operation }
    | Unsent (List { id : String, title : String })
    | Library (List { id : String, title : String })
    | Unknown


events : (Event -> msg) -> Sub msg
events toMsg =
    deviceEvents (Decode.decodeValue eventDecoder >> Result.withDefault Unknown >> toMsg)


eventDecoder : Decoder Event
eventDecoder =
    let
        listed =
            Decode.list
                (Decode.map2 (\id title -> { id = id, title = title })
                    (Decode.field "id" Decode.string)
                    (Decode.field "title" Decode.string)
                )

        operations name =
            Decode.field name (Decode.list Protocol.operationDecoder)
    in
    Decode.oneOf
        [ Decode.field "stored" (Decode.map2 Stored (Decode.field "site" Decode.string) (Decode.field "seq" Decode.int))
        , Decode.field "recalled"
            (Decode.map5 Recalled
                (Decode.field "identity" (Decode.nullable Protocol.identityDecoder))
                (Decode.field "role" Access.roleDecoder)
                (Decode.field "people" (Decode.dict Access.personDecoder))
                (Decode.field "title" Decode.string)
                (operations "operations")
            )
            |> Decode.map GotRecalled
        , Decode.map Beginning (operations "beginning")
        , Decode.field "leftover"
            (Decode.map3 (\reason all edits -> Leftover { reason = reason, operations = all, edits = edits })
                (Decode.field "reason" Decode.string)
                (operations "operations")
                (operations "edits")
            )
        , Decode.field "unsent" (Decode.map Unsent listed)
        , Decode.field "library" (Decode.map Library listed)
        ]


run : String -> Value -> Cmd msg
run name value =
    toDevice (Encode.object [ ( "name", Encode.string name ), ( "value", value ) ])


{-| Store edits of ours. `Stored` says when they are safe.
-}
keep : Identity -> List Operation -> Cmd msg
keep identity operations =
    run "keep"
        (Encode.object
            [ ( "identity", Protocol.encodeIdentity identity )
            , ( "operations", Encode.list Protocol.encodeOperation operations )
            ]
        )


{-| Forget the edits of a site whose changes were given up.
-}
dropSite : String -> Cmd msg
dropSite site =
    run "dropSite" (Encode.string site)


{-| Forget the edits of closed pages that the server would not take.
-}
dropLeftovers : String -> Cmd msg
dropLeftovers id =
    run "dropLeftovers" (Encode.string id)


{-| Forget a document that can no longer be opened, unless it has unsent edits.
-}
dropCopy : String -> Cmd msg
dropCopy id =
    run "dropCopy" (Encode.string id)


{-| Forget a document, unsent edits included.
-}
dropDocument : String -> Cmd msg
dropDocument id =
    run "dropDocument" (Encode.string id)


{-| Ask which documents have edits that no server has. The answer is `Unsent`.
-}
unsent : Cmd msg
unsent =
    run "unsent" Encode.null


{-| Ask which documents open without a connection. The answer is `Library`.
-}
library : Cmd msg
library =
    run "library" Encode.null


signedIn : Person -> Cmd msg
signedIn person =
    run "signedIn" (Encode.string person.id)


{-| Forget everything this account has here.
-}
signedOut : Cmd msg
signedOut =
    run "signedOut" Encode.null


{-| This account signed out to make room for another. Forget it too, unless some
of its edits were never sent. Those wait until it is back.
-}
replaced : Cmd msg
replaced =
    run "replaced" Encode.null
