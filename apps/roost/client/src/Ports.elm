port module Ports exposing (command, fromCall)

{-| The only way to and from public/call.js.
-}

import Json.Encode exposing (Value)


port toCall : { name : String, value : Value } -> Cmd msg


port fromCall : (Value -> msg) -> Sub msg


command : String -> Value -> Cmd msg
command name value =
    toCall { name = name, value = value }
