module Comments exposing (Imported, Message, Place, Thread, adopt, anchors, around, delete, edit, messages, path, places, reply, resolve, start, threads)

{-| Conversations beside the text. A thread is anchored by the mark
`comment:<thread>`. Each message is a record `comment/<thread>/<site>/<number>`
that only its author may change, and `resolved/<thread>` closes the thread.

Other people write these records, so nothing in them is trusted to be well
formed. A record that makes no sense is left out.

-}

import Dict exposing (Dict)
import Json.Decode as Decode
import Json.Encode as Encode
import Notes
import Operation exposing (Edge(..), Operation)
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
                                        Just { position = position, quote = quote ++ Notes.words piece.attributes piece.text }

                                    Nothing ->
                                        Just { position = at, quote = Notes.words piece.attributes piece.text }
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


{-| The edges of a stretch of text, which what is typed beside it does not move.
-}
around : Int -> Int -> Text -> { from : Edge, to : Edge }
around from to shown =
    { from =
        case Text.caretAt (from + 1) shown of
            After id ->
                Before id

            edge ->
                edge
    , to = Text.caretAt to shown
    }


{-| A conversation from a file, about a stretch of the text as it was shown.
-}
type alias Imported =
    { from : Int, to : Int, said : List String, resolved : Bool }


{-| Begin the conversations of a file that was just added.
-}
adopt : Int -> Text -> List Imported -> String -> Text -> ( Text, List Operation )
adopt now shown given site doc =
    let
        also change ( current, done ) =
            change current |> Tuple.mapSecond (\more -> more :: done)

        begin { from, to, said, resolved } sofar =
            case said of
                first :: rest ->
                    let
                        edges =
                            around from to shown

                        ( thread, begun ) =
                            start site { from = edges.from, to = edges.to, text = first, at = now } (Tuple.first sofar)

                        told =
                            List.foldl (\words -> also (reply site (path thread) { text = words, at = now }))
                                (also (always begun) sofar)
                                rest
                    in
                    if resolved then
                        also (resolve site thread True) told

                    else
                        told

                [] ->
                    sofar
    in
    List.foldl begin ( doc, [] ) given
        |> Tuple.mapSecond (List.reverse >> List.concat)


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
