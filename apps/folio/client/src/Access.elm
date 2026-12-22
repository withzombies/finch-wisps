module Access exposing (Person, Role(..), ability, canComment, canEdit, encodeRole, permits, personDecoder, roleDecoder, roleName, unknownPerson)

{-| Who may do what, matching src/model/access.finch. The server decides. This side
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


{-| For telling someone what they may do now.
-}
ability : Role -> String
ability role =
    case role of
        Viewer ->
            "only read this document"

        Commenter ->
            "comment and suggest changes, but not edit"

        _ ->
            "edit this document"


{-| Whether the server would accept an operation of our own, whatever else is
sent with it. `Proposed.lawful` is about the rest of what a commenter may do.
-}
permits : Role -> Operation -> Bool
permits role op =
    case op.change of
        SetMark mark ->
            canEdit role
                || (canComment role
                        && (List.any (\kind -> String.startsWith kind mark.name) [ "suggest-delete:", "suggest-format:" ]
                                || (mark.value /= Nothing && String.startsWith "comment:" mark.name)
                           )
                   )

        Put _ key _ ->
            canEdit role || (key /= "title" && not (List.any (\kind -> String.startsWith kind key) [ "table/", "version/" ]) && canComment role)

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
