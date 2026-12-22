module Past exposing (Comparison, Fate(..), Moment, Named, Passage, comparisonDecoder, encodeVersion, momentsDecoder, name, named, none, plain, rename, summary, unname)

{-| Versions of a document. One is known by the last edit of each site that it
includes, never by a place in the log, because edits can reach a server late.
-}

import Access exposing (Person, personDecoder)
import Claims
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode exposing (Value)
import Operation exposing (CharId, Operation, Version, scalars)
import Restore
import Text exposing (Records, Text)


{-| Edits made close together, and the whole document's version after them.
-}
type alias Moment =
    { version : Version, began : Int, ended : Int, people : List Person }


type Fate
    = Same
    | Added
    | Removed
    | Restyled
    | Accepted


type alias Passage =
    { text : String, attributes : Dict String String, fate : Fate, by : Maybe Int }


{-| A version as it looked, with what had changed since another one.
-}
type alias Comparison =
    { title : Maybe String
    , formerTitle : Maybe String
    , passages : List Passage
    , ending : Dict String String
    , gone : List String
    , people : List Person
    }


{-| Before anything was written.
-}
none : Version
none =
    Dict.empty


encodeVersion : Version -> Value
encodeVersion version =
    Encode.object [ ( "seen", Encode.dict identity Encode.int version ) ]


{-| Oldest first. The server sends only what each adds to the one before, and
the first adds to `base`.
-}
momentsDecoder : Version -> Decoder (List Moment)
momentsDecoder base =
    let
        each =
            Decode.map4 Moment
                (Decode.field "seen" (Decode.dict Decode.int))
                (Decode.field "began" Decode.int)
                (Decode.field "ended" Decode.int)
                (Decode.field "people" (Decode.list personDecoder))

        pile moment ( before, done ) =
            let
                version =
                    Dict.union moment.version before
            in
            ( version, { moment | version = version } :: done )
    in
    Decode.list each
        |> Decode.map (List.foldl pile ( base, [] ) >> Tuple.second >> List.reverse)


comparisonDecoder : Decoder Comparison
comparisonDecoder =
    Decode.map6 Comparison
        (Decode.field "title" (Decode.nullable Decode.string))
        (Decode.field "formerTitle" (Decode.nullable Decode.string))
        (Decode.field "passages"
            (Decode.list
                (Decode.map4 Passage
                    (Decode.field "text" Decode.string)
                    (Decode.field "attributes" (Decode.dict Decode.string))
                    (Decode.at [ "fate", "case" ] Decode.string |> Decode.map fateNamed)
                    (Decode.field "by" (Decode.nullable Decode.int))
                )
            )
        )
        (Decode.field "ending" (Decode.dict Decode.string))
        (Decode.field "gone" (Decode.list Decode.string))
        (Decode.field "people" (Decode.list personDecoder))


fateNamed : String -> Fate
fateNamed word =
    case word of
        "added" ->
            Added

        "removed" ->
            Removed

        "restyled" ->
            Restyled

        "accepted" ->
            Accepted

        _ ->
            Same


{-| The version alone, without what had been removed before it.
-}
plain : Comparison -> Restore.Revision
plain comparison =
    { runs =
        comparison.passages
            |> List.filter (.fate >> (/=) Removed)
            |> List.map (\passage -> { text = passage.text, attributes = passage.attributes })
    , ending = comparison.ending
    , gone = comparison.gone
    }


{-| Who did what, in words.
-}
summary : Comparison -> List String
summary comparison =
    let
        part ( verb, fate, proposed ) index =
            let
                words =
                    comparison.passages
                        |> List.filter (\passage -> passage.fate == fate && passage.by == Just index && Claims.isProposed passage.attributes == proposed)
                        |> List.map
                            (\passage ->
                                if Dict.member "note" passage.attributes then
                                    String.replace "￼" "" passage.text

                                else
                                    passage.text
                            )
                        |> String.concat

                -- Each picture is one character. See Rich.elm.
                pictures =
                    String.length (String.filter ((==) '￼') words)

                characters =
                    scalars words - pictures

                counted =
                    List.filterMap identity [ amount characters "character", amount pictures "picture" ]
            in
            if List.isEmpty counted then
                Nothing

            else
                Just (verb ++ " " ++ String.join " and " counted)

        amount number what =
            case number of
                0 ->
                    Nothing

                1 ->
                    Just ("1 " ++ what)

                _ ->
                    Just (String.fromInt number ++ " " ++ what ++ "s")

        did ( index, person ) =
            [ ( "added", Added, False )
            , ( "suggested", Added, True )
            , ( "accepted", Accepted, False )
            , ( "removed", Removed, False )
            , ( "took back", Removed, True )
            , ( "reformatted", Restyled, False )
            ]
                |> List.filterMap (\each -> part each index)
                |> String.join ", "
                |> (\words ->
                        if words == "" then
                            Nothing

                        else
                            Just (person.display ++ " " ++ words)
                   )

        renamed =
            if comparison.title == comparison.formerTitle then
                []

            else
                [ "Renamed from “" ++ Maybe.withDefault "Untitled" comparison.formerTitle ++ "” to “" ++ Maybe.withDefault "Untitled" comparison.title ++ "”" ]
    in
    renamed ++ List.filterMap did (List.indexedMap Tuple.pair comparison.people)



-- NAMED VERSIONS


{-| A version somebody gave a name. It is kept as a record of the document.
-}
type alias Named =
    { key : String, name : String, at : Int, version : Version, id : CharId }


prefix : String
prefix =
    "version/"


{-| Newest first. Other people write these, so ones that make no sense are
left out.
-}
named : Records -> List Named
named records =
    let
        read ( key, { id, value } ) =
            if String.startsWith prefix key then
                value
                    |> Maybe.andThen
                        (Decode.decodeString
                            (Decode.map3 (\words at version -> { key = key, name = String.left 100 words, at = at, version = version, id = id })
                                (Decode.field "name" Decode.string)
                                (Decode.field "at" Decode.int)
                                (Decode.field "seen" (Decode.dict Decode.int))
                            )
                            >> Result.toMaybe
                        )

            else
                Nothing
    in
    Dict.toList records |> List.filterMap read |> List.sortBy (.at >> negate)


name : { a | version : Version, ended : Int } -> String -> String -> Text -> ( Text, List Operation )
name moment words site doc =
    put (prefix ++ String.fromInt (Text.clock doc + 1) ++ "-" ++ site) { name = words, at = moment.ended, version = moment.version } site doc


rename : Named -> String -> String -> Text -> ( Text, List Operation )
rename old words =
    put old.key { name = words, at = old.at, version = old.version }


put : String -> { name : String, at : Int, version : Version } -> String -> Text -> ( Text, List Operation )
put key record site =
    Encode.object
        [ ( "name", Encode.string (String.left 100 record.name) )
        , ( "at", Encode.int record.at )
        , ( "seen", Encode.dict identity Encode.int record.version )
        ]
        |> Encode.encode 0
        |> Just
        |> Text.put site key


unname : Named -> String -> Text -> ( Text, List Operation )
unname old site =
    Text.put site old.key Nothing
