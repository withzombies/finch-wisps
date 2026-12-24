port module Ports exposing (Socket(..), chooseDocument, chooseImage, closeSocket, copy, focusEditor, guard, openSocket, print, reveal, send, showDialog, socket)

{-| What only JavaScript can do. The other half is public/folio.js.
-}

import Json.Decode as Decode
import Json.Encode as Encode exposing (Value)


port openSocket : String -> Cmd msg


{-| Close the socket at an address, unless another has replaced it.
-}
port closeSocket : String -> Cmd msg


port send : String -> Cmd msg


port command : Value -> Cmd msg


port socketEvents : (Value -> msg) -> Sub msg


{-| `Closed` says whether the connection had ever opened. When it had not, the
browser hides why, so the page has to ask over HTTP. `Refused` comes before it
when the server says that coming back would not help, with its closing code.
-}
type Socket
    = Opened
    | Closed Bool
    | Message String
    | Refused Int String


socket : (Socket -> msg) -> Sub msg
socket toMsg =
    let
        decoder =
            Decode.oneOf
                [ Decode.map Message (Decode.field "message" Decode.string)
                , Decode.map Closed (Decode.field "closed" Decode.bool)
                , Decode.map2 Refused (Decode.field "code" Decode.int) (Decode.field "reason" Decode.string)
                ]
    in
    socketEvents (Decode.decodeValue decoder >> Result.withDefault Opened >> toMsg)


run : String -> Value -> Cmd msg
run name value =
    command (Encode.object [ ( "name", Encode.string name ), ( "value", value ) ])


{-| Put the caret back in the text after a menu or a dialog.
-}
focusEditor : Cmd msg
focusEditor =
    run "focus" Encode.null


{-| Ask for a picture file, which goes in at the caret.
-}
chooseImage : Cmd msg
chooseImage =
    run "image" Encode.null


{-| Ask for a file from another program, whose text goes in at the caret.
-}
chooseDocument : Cmd msg
chooseDocument =
    run "import" Encode.null


print : Cmd msg
print =
    run "print" Encode.null


{-| Open a `dialog` element, by id, so that the rest of the page is inert.
-}
showDialog : String -> Cmd msg
showDialog id =
    run "dialog" (Encode.string id)


{-| Scroll to a comment's place in the text.
-}
reveal : String -> Cmd msg
reveal thread =
    run "reveal" (Encode.string thread)


copy : String -> Cmd msg
copy text =
    run "copy" (Encode.string text)


{-| Ask before leaving the page while there is unsent work.
-}
guard : Bool -> Cmd msg
guard unsaved =
    run "guard" (Encode.bool unsaved)
