module Comments exposing (Message, Place, Thread, anchors, delete, edit, messages, path, places, reply, resolve, start, threads)

{-| Conversations beside the text. A thread is anchored by the mark
`comment:<thread>`. Each message is a record `comment/<thread>/<site>/<number>`
that only its author may change, and `resolved/<thread>` closes the thread.

Other people write these records, so nothing in them is trusted to be well
formed. A record that makes no sense is left out.

-}

import Dict exposing (Dict)
import Json.Decode as Decode
import Json.Encode as Encode
import Operation exposing (Edge, Operation)
import Style
import Text exposing (Drawing, Records, Text)


type alias Message =
    { key : String, site : String, number : Int, text : String, at : Int, edited : Bool }


type alias Thread =
    { id : String, resolved : Bool, messages : List Message }


{-| Where a thread's anchor is in the text, and the words it covers.
-}
type alias Place =
    { position : Int, quote : String }


{-| What was said about each thing of a kind, oldest first: comments are kept as
`comment/<thread>/<site>/<number>`, and replies to suggestions as
`suggestion/<name>/reply/<site>/<number>`.
-}
messages : String -> Records -> Dict String (List Message)
messages kind records =
    let
        about key =
            case String.split "/" key of
                [ "comment", thread, site, number ] ->
                    Just { kind = "comment", thread = thread, site = site, number = number }

                [ "suggestion", name, "reply", site, number ] ->
                    Just { kind = "suggestion", thread = name, site = site, number = number }

                _ ->
                    Nothing

        note key record found =
            case ( about key, record.value ) of
                ( Just { thread, site, number }, Just value ) ->
                    case ( String.toInt number, Decode.decodeString bodyDecoder value ) of
                        ( Just order, Ok body ) ->
                            Dict.update thread
                                (\known ->
                                    Just
                                        ({ key = key, site = site, number = order, text = body.text, at = body.at, edited = body.edited }
                                            :: Maybe.withDefault [] known
                                        )
                                )
                                found

                        _ ->
                            found

                _ ->
                    found
    in
    Dict.filter (\key _ -> Maybe.map .kind (about key) == Just kind) records
        |> Dict.foldl note Dict.empty
        |> Dict.map (\_ -> List.sortBy (\message -> ( message.number, message.site )))


threads : Records -> List Thread
threads records =
    let
        isResolved thread =
            case Dict.get ("resolved/" ++ thread) records of
                Just record ->
                    record.value /= Nothing

                Nothing ->
                    False
    in
    messages "comment" records
        |> Dict.toList
        |> List.map (\( thread, said ) -> { id = thread, resolved = isResolved thread, messages = said })


places : Drawing -> Dict String Place
places drawing =
    let
        look piece ( at, found ) =
            ( at + piece.size
            , Dict.foldl
                (\name _ known ->
                    if Style.isComment name then
                        Dict.update (String.dropLeft 8 name)
                            (\place ->
                                case place of
                                    Just { position, quote } ->
                                        Just { position = position, quote = quote ++ piece.text }

                                    Nothing ->
                                        Just { position = at, quote = piece.text }
                            )
                            known

                    else
                        known
                )
                found
                piece.attributes
            )
    in
    Tuple.second (List.foldl look ( 0, Dict.empty ) drawing.pieces)


{-| The names of threads to show in the text.
-}
anchors : List Thread -> List String
anchors =
    List.filter (not << .resolved) >> List.map .id


type alias Body =
    { text : String, at : Int, edited : Bool }


bodyDecoder : Decode.Decoder Body
bodyDecoder =
    Decode.map3 Body
        (Decode.field "text" Decode.string)
        (Decode.oneOf [ Decode.field "at" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "edited" Decode.bool, Decode.succeed False ])


encodeBody : Body -> String
encodeBody body =
    Encode.encode 0
        (Encode.object
            [ ( "text", Encode.string (String.left 10000 body.text) )
            , ( "at", Encode.int body.at )
            , ( "edited", Encode.bool body.edited )
            ]
        )


{-| Begin a thread about the text between two edges. Returns its name too.
-}
start : String -> { from : Edge, to : Edge, text : String, at : Int } -> Text -> ( String, ( Text, List Operation ) )
start site { from, to, text, at } doc =
    let
        thread =
            site ++ "-" ++ String.fromInt (Text.clock doc + 1)

        ( marked, marking ) =
            Text.mark site { from = from, to = to, name = "comment:" ++ thread, value = Just "on" } doc

        ( done, saying ) =
            reply site (path thread) { text = text, at = at } marked
    in
    ( thread, ( done, marking ++ saying ) )


{-| The beginning of the names of a thread's messages.
-}
path : String -> String
path thread =
    "comment/" ++ thread


{-| Add a message to the conversation kept under a path.
-}
reply : String -> String -> { text : String, at : Int } -> Text -> ( Text, List Operation )
reply site under { text, at } doc =
    Text.put site
        (String.join "/" [ under, site, String.fromInt (Text.clock doc + 1) ])
        (Just (encodeBody { text = text, at = at, edited = False }))
        doc


edit : String -> Message -> String -> Text -> ( Text, List Operation )
edit site message text =
    Text.put site message.key (Just (encodeBody { text = text, at = message.at, edited = True }))


delete : String -> Message -> Text -> ( Text, List Operation )
delete site message =
    Text.put site message.key Nothing


resolve : String -> String -> Bool -> Text -> ( Text, List Operation )
resolve site thread done =
    Text.put site
        ("resolved/" ++ thread)
        (if done then
            Just "yes"

         else
            Nothing
        )
