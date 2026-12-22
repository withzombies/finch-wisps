module Protocol exposing (ClientMessage(..), Identity, ServerMessage(..), Welcome, encodeClientMessage, encodeIdentity, encodeOperation, identityDecoder, operationDecoder, serverMessageDecoder)

{-| The JSON messages of src/live/protocol.finch. The server rejects unknown and
missing keys, so these must match it exactly.
-}

import Access exposing (Person, Role, personDecoder, roleDecoder)
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Operation exposing (Change(..), CharId, Edge(..), Operation, Span, Version)


type alias Identity =
    { site : String, key : String }


type ClientMessage
    = Hello (Maybe Identity) Version (List ( String, Int ))
    | Edit (List Operation)
    | Point Edge Edge


{-| `people` names who is behind each site that ever wrote here, and `present`
lists the other sites connected now. Every server has our own edits up to
`kept`, so later ones must be kept here.
-}
type alias Welcome =
    { identity : Identity
    , role : Role
    , version : Version
    , kept : Int
    , operations : List Operation
    , people : Dict String Person
    , present : List String
    }


{-| `Saved` holds the number of our latest edit that this server has, and `Kept`
of the latest that every server has.
-}
type ServerMessage
    = Welcomed Welcome
    | Edited (List Operation)
    | Ruled (List Operation) String
    | Kept Int
    | Waiting Bool
    | Known (Dict String Person)
    | Saved Int
    | Refused String
    | AccessChanged Role
    | Arrived String Person
    | Departed String
    | Pointed String Edge Edge


encodeClientMessage : ClientMessage -> Value
encodeClientMessage message =
    case message of
        Hello identity version void ->
            variant "hello"
                [ ( "identity", nullable encodeIdentity identity )
                , ( "version", Encode.object [ ( "seen", Encode.dict identity_ Encode.int version ) ] )
                , ( "void", Encode.list (\( site, seq ) -> Encode.object [ ( "site", Encode.string site ), ( "seq", Encode.int seq ) ]) void )
                ]

        Edit operations ->
            variant "edit" [ ( "operations", Encode.list encodeOperation operations ) ]

        Point anchor head ->
            variant "point" [ ( "anchor", encodeEdge anchor ), ( "head", encodeEdge head ) ]


identity_ : a -> a
identity_ value =
    value


encodeIdentity : Identity -> Value
encodeIdentity value =
    Encode.object [ ( "site", Encode.string value.site ), ( "key", Encode.string value.key ) ]


{-| Without `void`, which is only for the server to say.
-}
encodeOperation : Operation -> Value
encodeOperation op =
    Encode.object
        [ ( "site", Encode.string op.site )
        , ( "seq", Encode.int op.seq )
        , ( "change"
          , case op.change of
                Insert id after text ->
                    variant "insert"
                        [ ( "id", encodeId id ), ( "after", nullable encodeId after ), ( "text", Encode.string text ) ]

                Delete targets ->
                    variant "delete" [ ( "spans", Encode.list encodeSpan targets ) ]

                SetMark mark ->
                    variant "mark"
                        [ ( "id", encodeId mark.id )
                        , ( "from", encodeEdge mark.from )
                        , ( "to", encodeEdge mark.to )
                        , ( "name", Encode.string mark.name )
                        , ( "value", nullable Encode.string mark.value )
                        ]

                Put id key value ->
                    variant "put"
                        [ ( "id", encodeId id ), ( "key", Encode.string key ), ( "value", nullable Encode.string value ) ]
          )
        ]


encodeEdge : Edge -> Value
encodeEdge edge =
    case edge of
        Before id ->
            variant "before" [ ( "id", encodeId id ) ]

        After id ->
            variant "after" [ ( "id", encodeId id ) ]

        End ->
            Encode.object [ ( "case", Encode.string "end" ) ]


encodeId : CharId -> Value
encodeId id =
    Encode.object [ ( "counter", Encode.int id.counter ), ( "site", Encode.string id.site ) ]


encodeSpan : Span -> Value
encodeSpan span =
    Encode.object [ ( "start", encodeId span.start ), ( "length", Encode.int span.length ) ]


variant : String -> List ( String, Value ) -> Value
variant name data =
    Encode.object [ ( "case", Encode.string name ), ( "data", Encode.object data ) ]


nullable : (a -> Value) -> Maybe a -> Value
nullable encode value =
    Maybe.withDefault Encode.null (Maybe.map encode value)


serverMessageDecoder : Decoder ServerMessage
serverMessageDecoder =
    byCase
        [ ( "welcome"
          , -- Finch names a payload without a label after its position.
            Decode.map Welcomed
                (Decode.field "_0" <|
                    Decode.map7 Welcome
                        (Decode.field "identity" identityDecoder)
                        (Decode.field "role" roleDecoder)
                        (Decode.at [ "version", "seen" ] (Decode.dict Decode.int))
                        (Decode.field "kept" Decode.int)
                        (Decode.field "operations" (Decode.list operationDecoder))
                        (Decode.field "people" (Decode.dict personDecoder))
                        (Decode.field "present" (Decode.list Decode.string))
                )
          )
        , ( "edit", Decode.map Edited (Decode.field "operations" (Decode.list operationDecoder)) )
        , ( "ruled"
          , Decode.map2 Ruled (Decode.field "operations" (Decode.list operationDecoder)) (Decode.field "notice" Decode.string)
          )
        , ( "kept", Decode.map Kept (Decode.field "seq" Decode.int) )
        , ( "waiting", Decode.map Waiting (Decode.field "_0" Decode.bool) )
        , ( "known", Decode.map Known (Decode.field "people" (Decode.dict personDecoder)) )
        , ( "saved", Decode.map Saved (Decode.field "seq" Decode.int) )
        , ( "refused", Decode.map Refused (Decode.field "reason" Decode.string) )
        , ( "access", Decode.map AccessChanged (Decode.field "role" roleDecoder) )
        , ( "arrived", Decode.map2 Arrived (Decode.field "site" Decode.string) (Decode.field "person" personDecoder) )
        , ( "departed", Decode.map Departed (Decode.field "site" Decode.string) )
        , ( "pointed"
          , Decode.map3 Pointed
                (Decode.field "site" Decode.string)
                (Decode.field "anchor" edgeDecoder)
                (Decode.field "head" edgeDecoder)
          )
        ]


identityDecoder : Decoder Identity
identityDecoder =
    Decode.map2 Identity (Decode.field "site" Decode.string) (Decode.field "key" Decode.string)


operationDecoder : Decoder Operation
operationDecoder =
    Decode.map4 Operation
        (Decode.field "site" Decode.string)
        (Decode.field "seq" Decode.int)
        (Decode.field "change" changeDecoder)
        (Decode.oneOf [ Decode.field "void" Decode.bool, Decode.succeed False ])


changeDecoder : Decoder Change
changeDecoder =
    byCase
        [ ( "insert"
          , Decode.map3 Insert
                (Decode.field "id" idDecoder)
                (Decode.field "after" (Decode.nullable idDecoder))
                (Decode.field "text" Decode.string)
          )
        , ( "delete", Decode.map Delete (Decode.field "spans" (Decode.list spanDecoder)) )
        , ( "mark"
          , Decode.map5 (\id from to name value -> SetMark { id = id, from = from, to = to, name = name, value = value })
                (Decode.field "id" idDecoder)
                (Decode.field "from" edgeDecoder)
                (Decode.field "to" edgeDecoder)
                (Decode.field "name" Decode.string)
                (Decode.field "value" (Decode.nullable Decode.string))
          )
        , ( "put"
          , Decode.map3 Put
                (Decode.field "id" idDecoder)
                (Decode.field "key" Decode.string)
                (Decode.field "value" (Decode.nullable Decode.string))
          )
        ]


edgeDecoder : Decoder Edge
edgeDecoder =
    Decode.oneOf
        [ byCase
            [ ( "before", Decode.map Before (Decode.field "id" idDecoder) )
            , ( "after", Decode.map After (Decode.field "id" idDecoder) )
            ]
        , Decode.field "case" Decode.string
            |> Decode.andThen
                (\name ->
                    if name == "end" then
                        Decode.succeed End

                    else
                        Decode.fail ("unknown edge " ++ name)
                )
        ]


idDecoder : Decoder CharId
idDecoder =
    Decode.map2 CharId (Decode.field "counter" Decode.int) (Decode.field "site" Decode.string)


spanDecoder : Decoder Span
spanDecoder =
    Decode.map2 Span (Decode.field "start" idDecoder) (Decode.field "length" Decode.int)


byCase : List ( String, Decoder a ) -> Decoder a
byCase cases =
    let
        pick name =
            case List.filter (Tuple.first >> (==) name) cases of
                ( _, decoder ) :: _ ->
                    Decode.field "data" decoder

                [] ->
                    Decode.fail ("unknown case " ++ name)
    in
    Decode.field "case" Decode.string |> Decode.andThen pick
