module Editor.Surface exposing (Event(..), Mode(..), overlay, preview, settled, view)

{-| The page of text itself, drawn by the `folio-editor` element in
client/editor. It keeps the caret and reports what the person means to do.
-}

import Access exposing (Person)
import Claims
import Comments exposing (Imported)
import Dict exposing (Dict)
import Html exposing (Html, node)
import Html.Attributes exposing (attribute, class, property)
import Html.Events exposing (on, stopPropagationOn)
import Html.Lazy exposing (lazy5)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Look exposing (Range)
import Past exposing (Comparison, Fate(..))
import Peers exposing (Peer)
import Rich exposing (Action(..), Command(..), Pasted)
import Session exposing (Session)
import Text exposing (Drawing)


type Mode
    = Editing
    | Suggesting
    | Reading


{-| `Did` is an edit made on a revision, at a time in milliseconds. `Asked` is
a keyboard shortcut for something outside the text, by name. `Remarked` has the
comments of a file that was just added, placed on a revision.
-}
type Event
    = Did Float Int Range Action
    | Selected Int (Maybe { anchor : Int, head : Int })
    | Asked String
    | Pressed String
    | Remarked Int (List Imported)


view : Mode -> Session -> Html Event
view mode session =
    lazy5 surface mode session.screen.drawing session.screen.gone session.screen.revision session.placed


surface : Mode -> Drawing -> List String -> Int -> { serial : Int, anchor : Int, head : Int } -> Html Event
surface mode drawing gone revision placed =
    node "folio-editor"
        [ property "mode" (Encode.string (modeName mode))
        , property "content"
            (Encode.object
                [ ( "revision", Encode.int revision )
                , ( "pieces"
                  , Encode.list
                        (\piece ->
                            Encode.object
                                [ ( "site", Encode.string piece.start.site )
                                , ( "counter", Encode.int piece.start.counter )
                                , ( "size", Encode.int piece.size )
                                , ( "text", Encode.string piece.text )
                                , ( "attributes", attributes piece.attributes )
                                ]
                        )
                        drawing.pieces
                  )
                , ( "ending", attributes drawing.ending )
                , ( "gone", Encode.list Encode.string gone )
                , ( "placed"
                  , Encode.object
                        [ ( "serial", Encode.int placed.serial )
                        , ( "anchor", Encode.int placed.anchor )
                        , ( "head", Encode.int placed.head )
                        ]
                  )
                ]
            )

        -- Elm draws at once for an event that stops here, so the letter is on
        -- the page before the key press is over.
        , stopPropagationOn "intent" (Decode.field "detail" intentDecoder |> Decode.map (\event -> ( event, True )))
        , on "select-text" (Decode.field "detail" selectionDecoder)
        , on "ask" (Decode.at [ "detail", "name" ] Decode.string |> Decode.map Asked)
        , on "press-comment" (Decode.at [ "detail", "thread" ] Decode.string |> Decode.map Pressed)
        ]
        []


{-| An earlier version, to look at only. `serial` must change with the rest.
Changes are drawn as attributes that no document can hold, since the server
refuses names it does not know.
-}
preview : Int -> Bool -> Comparison -> Html msg
preview =
    Html.Lazy.lazy3
        (\serial changes version ->
            let
                passages =
                    if changes then
                        version.passages

                    else
                        List.filter (.fate >> (/=) Removed) version.passages

                people =
                    Dict.fromList (List.indexedMap Tuple.pair version.people)

                -- The colour, then the name.
                marked passage =
                    case ( changes, passage.by |> Maybe.andThen (\index -> Dict.get index people), fateName passage.fate ) of
                        ( True, Just person, Just name ) ->
                            Dict.insert name (String.fromInt (Peers.colour person) ++ " " ++ person.display) (Claims.dressed passage.attributes)

                        _ ->
                            Claims.dressed passage.attributes

                -- A paragraph that is gone must not split one that is not,
                -- unless it is in a table, where it is a cell.
                words passage =
                    if passage.fate == Removed && not (Dict.member "cell" passage.attributes) then
                        String.replace "\n" "¶" passage.text

                    else
                        passage.text
            in
            node "folio-editor"
                [ property "mode" (Encode.string "read")
                , property "content"
                    (Encode.object
                        [ ( "revision", Encode.int serial )
                        , ( "pieces"
                          , Encode.list
                                (\passage -> Encode.object [ ( "text", Encode.string (words passage) ), ( "attributes", attributes (marked passage) ) ])
                                passages
                          )
                        , ( "ending", attributes (Claims.dressed version.ending) )
                        , ( "gone", Encode.list Encode.string version.gone )
                        ]
                    )
                ]
                []
        )


fateName : Fate -> Maybe String
fateName fate =
    case fate of
        Added ->
            Just "change:added"

        Removed ->
            Just "change:removed"

        Restyled ->
            Just "change:restyled"

        Accepted ->
            Just "change:accepted"

        Same ->
            Nothing


attributes : Dict String String -> Value
attributes =
    Encode.dict identity Encode.string


modeName : Mode -> String
modeName mode =
    case mode of
        Editing ->
            "edit"

        Suggesting ->
            "suggest"

        Reading ->
            "read"


{-| The text with every suggestion settled, to look at only.
-}
settled : List String -> Drawing -> Html msg
settled =
    Html.Lazy.lazy2
        (\gone drawing ->
            preview 0
                False
                { title = Nothing
                , formerTitle = Nothing
                , passages = List.map (\piece -> { text = piece.text, attributes = piece.attributes, fate = Same, by = Nothing }) drawing.pieces
                , ending = drawing.ending
                , gone = gone
                , people = []
                }
        )


{-| Other people's carets, which comments to mark and whose suggestions are
whose, laid over the text. It must directly follow the surface.
-}
overlay : { peers : List Peer, threads : List String, active : Maybe String, suggesters : Dict String Person } -> Html msg
overlay { peers, threads, active, suggesters } =
    node "folio-overlay"
        [ class "overlay"
        , attribute "aria-hidden" "true"
        , property "state"
            (Encode.object
                [ ( "peers"
                  , Encode.list
                        (\peer ->
                            Encode.object
                                [ ( "site", Encode.string peer.site )
                                , ( "name", Encode.string peer.person.display )
                                , ( "colour", Encode.int (Peers.colour peer.person) )
                                , ( "anchor", Encode.int peer.anchor )
                                , ( "head", Encode.int peer.head )
                                ]
                        )
                        peers
                  )
                , ( "threads", Encode.list Encode.string threads )
                , ( "suggesters"
                  , Encode.dict identity
                        (\person -> Encode.object [ ( "name", Encode.string person.display ), ( "colour", Encode.int (Peers.colour person) ) ])
                        suggesters
                  )
                , ( "active", Maybe.withDefault Encode.null (Maybe.map Encode.string active) )
                ]
            )
        ]
        []


selectionDecoder : Decoder Event
selectionDecoder =
    Decode.map2 Selected
        (Decode.field "revision" Decode.int)
        (Decode.maybe
            (Decode.map2 (\anchor head -> { anchor = anchor, head = head })
                (Decode.field "anchor" Decode.int)
                (Decode.field "head" Decode.int)
            )
        )


intentDecoder : Decoder Event
intentDecoder =
    Decode.field "kind" Decode.string
        |> Decode.andThen
            (\kind ->
                if kind == "remark" then
                    Decode.map2 Remarked (Decode.field "revision" Decode.int) (Decode.field "remarks" (Decode.list remarkDecoder))

                else
                    Decode.map4 Did
                        (Decode.field "time" Decode.float)
                        (Decode.field "revision" Decode.int)
                        (Decode.map2 Range (Decode.field "from" Decode.int) (Decode.field "to" Decode.int))
                        (actionDecoder kind)
            )


remarkDecoder : Decoder Imported
remarkDecoder =
    Decode.map4 Imported
        (Decode.field "from" Decode.int)
        (Decode.field "to" Decode.int)
        (Decode.field "messages" (Decode.list Decode.string))
        (Decode.field "resolved" Decode.bool)


actionDecoder : String -> Decoder Action
actionDecoder kind =
    case kind of
        "insert" ->
            Decode.map Insert (Decode.field "text" Decode.string)

        "paste" ->
            Decode.map Paste pastedDecoder

        "drop" ->
            Decode.map Drop pastedDecoder

        "note" ->
            Decode.succeed (InsertNote { atEnd = False })

        "endnote" ->
            Decode.succeed (InsertNote { atEnd = True })

        "next-row" ->
            Decode.succeed (Table NextRow)

        "fill-cell" ->
            Decode.map FillCell (Decode.field "value" Decode.string)

        "width" ->
            Decode.map (Set "width") (Decode.field "value" (Decode.nullable Decode.string))

        "split" ->
            Decode.succeed Split

        "remove" ->
            Decode.succeed Remove

        "backspace" ->
            Decode.succeed Backspace

        "remove-forward" ->
            Decode.succeed RemoveForward

        "toggle" ->
            Decode.map Toggle (Decode.field "value" Decode.string)

        "toggle-block" ->
            Decode.map ToggleBlock (Decode.field "value" Decode.string)

        "block" ->
            Decode.map (SetBlock "block") (Decode.field "value" (Decode.nullable Decode.string))

        "indent" ->
            Decode.map Indent (Decode.field "value" Decode.int)

        _ ->
            Decode.fail ("unknown intent " ++ kind)


pastedDecoder : Decoder Pasted
pastedDecoder =
    Decode.map2 (\runs ending -> { runs = runs, ending = ending })
        (Decode.field "runs"
            (Decode.list
                (Decode.map2 (\text looks -> { text = text, attributes = looks })
                    (Decode.field "text" Decode.string)
                    (Decode.field "attributes" (Decode.dict Decode.string))
                )
            )
        )
        (Decode.field "ending" (Decode.dict Decode.string))
