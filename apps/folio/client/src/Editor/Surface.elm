module Editor.Surface exposing (Event(..), Mode(..), overlay, preview, view)

{-| The page of text itself, drawn by the `folio-editor` element in
client/editor. It keeps the caret and reports what the person means to do.
-}

import Dict exposing (Dict)
import Html exposing (Html, node)
import Html.Attributes exposing (attribute, class, property)
import Html.Events exposing (on, stopPropagationOn)
import Html.Lazy exposing (lazy4)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Look exposing (Range)
import Past exposing (Comparison, Fate(..))
import Peers exposing (Peer)
import Rich exposing (Action(..))
import Session exposing (Session)
import Text exposing (Drawing)


type Mode
    = Editing
    | Commenting
    | Reading


{-| `Did` is an edit made on a revision, at a time in milliseconds. `Asked` is
a keyboard shortcut for something outside the text, by name.
-}
type Event
    = Did Float Int Range Action
    | Selected Int (Maybe { anchor : Int, head : Int })
    | Asked String
    | Pressed String


view : Mode -> Session -> Html Event
view mode session =
    lazy4 surface mode session.screen.drawing session.screen.revision session.placed


surface : Mode -> Drawing -> Int -> { serial : Int, anchor : Int, head : Int } -> Html Event
surface mode drawing revision placed =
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
                            Dict.insert name (String.fromInt (Peers.colour person) ++ " " ++ person.display) passage.attributes

                        _ ->
                            passage.attributes

                -- A paragraph that is gone must not split one that is not.
                words passage =
                    if passage.fate == Removed then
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
                        , ( "ending", attributes version.ending )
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

        Commenting ->
            "comment"

        Reading ->
            "read"


{-| Other people's carets and which comments to mark, laid over the text. It
must directly follow the surface.
-}
overlay : { peers : List Peer, threads : List String, active : Maybe String } -> Html msg
overlay { peers, threads, active } =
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
    Decode.map4 Did
        (Decode.field "time" Decode.float)
        (Decode.field "revision" Decode.int)
        (Decode.map2 Range (Decode.field "from" Decode.int) (Decode.field "to" Decode.int))
        (Decode.field "kind" Decode.string |> Decode.andThen actionDecoder)


actionDecoder : String -> Decoder Action
actionDecoder kind =
    case kind of
        "insert" ->
            Decode.map Insert (Decode.field "text" Decode.string)

        "paste" ->
            Decode.map2 (\runs ending -> Paste { runs = runs, ending = ending })
                (Decode.field "runs"
                    (Decode.list
                        (Decode.map2 (\text looks -> { text = text, attributes = looks })
                            (Decode.field "text" Decode.string)
                            (Decode.field "attributes" (Decode.dict Decode.string))
                        )
                    )
                )
                (Decode.field "ending" (Decode.dict Decode.string))

        "split" ->
            Decode.succeed Split

        "remove" ->
            Decode.succeed Remove

        "backspace" ->
            Decode.succeed Backspace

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
