module Access exposing (Person, Role(..), canComment, canEdit, encodeRole, permits, personDecoder, roleDecoder, roleName, unknownPerson)

{-| Who may do what, matching src/access.finch. The server decides. This side
only avoids offering what would be refused.
-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Operation exposing (Change(..), Operation)


type Role
    = Viewer
    | Commenter
    | Editor
    | Owner


type alias Person =
    { id : String, name : String, display : String }


unknownPerson : Person
unknownPerson =
    { id = "", name = "", display = "Someone" }


canEdit : Role -> Bool
canEdit role =
    role == Editor || role == Owner


canComment : Role -> Bool
canComment role =
    role /= Viewer


{-| Whether the server would accept an operation of our own.
-}
permits : Role -> Operation -> Bool
permits role op =
    case op.change of
        SetMark mark ->
            canEdit role || (String.startsWith "comment:" mark.name && mark.value /= Nothing && canComment role)

        Put _ key _ ->
            canEdit role || (key /= "title" && not (String.startsWith "version/" key) && canComment role)

        _ ->
            canEdit role


roles : List ( String, Role )
roles =
    [ ( "viewer", Viewer ), ( "commenter", Commenter ), ( "editor", Editor ), ( "owner", Owner ) ]


roleName : Role -> String
roleName role =
    roles
        |> List.filter (Tuple.second >> (==) role)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault "viewer"


encodeRole : Role -> Value
encodeRole role =
    Encode.object [ ( "case", Encode.string (roleName role) ) ]


roleDecoder : Decoder Role
roleDecoder =
    Decode.field "case" Decode.string
        |> Decode.andThen
            (\name ->
                case List.filter (Tuple.first >> (==) name) roles of
                    ( _, role ) :: _ ->
                        Decode.succeed role

                    [] ->
                        Decode.fail ("unknown role " ++ name)
            )


personDecoder : Decoder Person
personDecoder =
    Decode.map3 Person
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "display" Decode.string)
