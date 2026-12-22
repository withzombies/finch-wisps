module Claims exposing (Board, Change, Kind(..), Segment, Shown, annotate, changeOf, cut, dressed, encodeChange, isEmpty, isProposed, kindOf, markName, newName, plain, read, readThrough, shown, suggester, within)

{-| Which text is only proposed, matching src/suggestions.finch.

A suggestion is named `<site>-<number>` and is nothing but marks, called
`suggest-insert:<name>`, `suggest-delete:<name>` and `suggest-format:<name>`.
Such a mark speaks about characters by id, never by place: one from character 5
to character 9 of a site covers exactly those, wherever they are now, and not
what someone typed between them. Accepting therefore cannot accept words that
nobody had seen. For each character and name the newest mark wins.

-}

import Array exposing (Array)
import Copies exposing (Copy)
import Dict exposing (Dict)
import Json.Decode as Decode
import Json.Encode as Encode
import Operation exposing (CharId, Edge(..), Mark, advance, isNewer)
import Style exposing (Attributes)
import Text exposing (Drawing, Text)
import Text.Draw exposing (Piece)


type Kind
    = Insertion
    | Removal
    | Formatting


prefix : Kind -> String
prefix kind =
    case kind of
        Insertion ->
            "suggest-insert:"

        Removal ->
            "suggest-delete:"

        Formatting ->
            "suggest-format:"


markName : Kind -> String -> String
markName kind suggestion =
    prefix kind ++ suggestion


{-| What the name of a mark says, or nothing when it is some other mark.
-}
kindOf : String -> Maybe ( Kind, String )
kindOf name =
    if not (String.startsWith "suggest-" name) then
        Nothing

    else
        [ Insertion, Removal, Formatting ]
            |> List.filter (\kind -> String.startsWith (prefix kind) name)
            |> List.head
            |> Maybe.map (\kind -> ( kind, String.dropLeft (String.length (prefix kind)) name ))


{-| The site that made a suggestion.
-}
suggester : String -> String
suggester suggestion =
    String.split "-" suggestion |> List.reverse |> List.drop 1 |> List.reverse |> String.join "-"


newName : String -> Text -> String
newName site doc =
    site ++ "-" ++ String.fromInt (Text.clock doc + 1)


{-| A proposed change of look. `Nothing` clears an attribute.
-}
type alias Change =
    Dict String (Maybe String)


encodeChange : Int -> Change -> String
encodeChange at change =
    Encode.encode 0
        (Encode.object
            [ ( "at", Encode.int at )
            , ( "set", Encode.dict identity (Maybe.map Encode.string >> Maybe.withDefault Encode.null) change )
            ]
        )


{-| Other people write these, so only what the editor knows is kept.
-}
changeOf : String -> Change
changeOf value =
    Decode.decodeString (Decode.field "set" (Decode.dict (Decode.nullable Decode.string))) value
        |> Result.withDefault Dict.empty
        |> Dict.filter
            (\name each ->
                not (Style.isContent name)
                    && (case each of
                            Just new ->
                                not (Dict.isEmpty (Style.clean (Dict.singleton name new)))

                            Nothing ->
                                List.member name Style.everyName
                       )
            )


{-| The marks in force: for each site, stretches of its characters in order, and
for the end of the document. The keys of `values` are names of marks.
-}
type alias Board =
    { sites : Dict String (Array Segment), ending : Dict String String }


type alias Segment =
    { low : Int, high : Int, values : Dict String String }


type alias Claim =
    { low : Int, high : Int, mark : Mark }


isEmpty : Board -> Bool
isEmpty board =
    Dict.isEmpty board.sites && Dict.isEmpty board.ending


read : List Mark -> Board
read =
    readThrough []


{-| As `read`, where a mark also covers the copies undo has made since of the
characters it names.
-}
readThrough : List Copy -> List Mark -> Board
readThrough copies marks =
    let
        note mark (( spans, endings ) as found) =
            if kindOf mark.name == Nothing then
                found

            else
                case ( mark.from, mark.to ) of
                    ( Before low, After high ) ->
                        if low.site /= high.site || low.counter > high.counter then
                            found

                        else
                            ( Copies.expand (List.filter (\copy -> copy.new.counter > mark.id.counter) copies)
                                [ { start = low, length = high.counter - low.counter + 1 } ]
                                |> List.foldl (add mark) spans
                            , endings
                            )

                    ( End, End ) ->
                        ( spans, mark :: endings )

                    _ ->
                        found

        add mark span =
            Dict.update span.start.site
                (\known ->
                    Just ({ low = span.start.counter, high = span.start.counter + span.length - 1, mark = mark } :: Maybe.withDefault [] known)
                )

        ( bySite, atEnd ) =
            List.foldl note ( Dict.empty, [] ) marks
    in
    { sites = Dict.map (\_ claims -> sweep (List.sortBy .low claims) [] 0 [] |> Array.fromList) bySite
    , ending = newest atEnd
    }


{-| Cut what the claims cover wherever the answer may change.
-}
sweep : List Claim -> List Claim -> Int -> List Segment -> List Segment
sweep opening active at done =
    case ( opening, active ) of
        ( [], [] ) ->
            List.reverse done

        ( next :: later, [] ) ->
            sweep later [ next ] next.low done

        ( next :: later, first :: others ) ->
            if next.low <= at then
                sweep later (next :: active) at done

            else
                step opening active at (min (next.low - 1) (List.foldl (.high >> min) first.high others)) done

        ( [], first :: others ) ->
            step opening active at (List.foldl (.high >> min) first.high others) done


step : List Claim -> List Claim -> Int -> Int -> List Segment -> List Segment
step opening active at stop done =
    let
        values =
            newest (List.map .mark active)
    in
    sweep opening
        (List.filter (\claim -> claim.high > stop) active)
        (stop + 1)
        (if Dict.isEmpty values then
            done

         else
            { low = at, high = stop, values = values } :: done
        )


newest : List Mark -> Dict String String
newest marks =
    let
        keep mark best =
            case Dict.get mark.name best of
                Just other ->
                    if isNewer other.id mark.id then
                        best

                    else
                        Dict.insert mark.name mark best

                Nothing ->
                    Dict.insert mark.name mark best
    in
    List.foldl keep Dict.empty marks
        |> Dict.toList
        |> List.filterMap (\( name, mark ) -> Maybe.map (Tuple.pair name) mark.value)
        |> Dict.fromList


{-| Neighbouring characters by one site, at a position, with their accepted
attributes and the suggestions about them.
-}
type alias Shown =
    { position : Int, start : CharId, text : String, size : Int, attributes : Attributes, proposals : Dict String String }


{-| The drawing, cut where suggestions begin and end.
-}
shown : Board -> Drawing -> List Shown
shown board drawing =
    let
        place piece ( at, done ) =
            ( at + piece.size
            , List.foldl
                (\part found -> { part | position = at + part.position } :: found)
                done
                (cut (Dict.get piece.start.site board.sites) { piece | attributes = plain piece.attributes })
            )
    in
    List.foldl place ( 0, [] ) drawing.pieces |> Tuple.second |> List.reverse


{-| Without anything about suggestions.
-}
plain : Attributes -> Attributes
plain attributes =
    if List.any (String.startsWith "suggest-") (Dict.keys attributes) then
        Dict.filter (\name _ -> not (String.startsWith "suggest-" name)) attributes

    else
        attributes


{-| Whether text with these attributes is not accepted yet.
-}
isProposed : Attributes -> Bool
isProposed attributes =
    Dict.keys attributes |> List.any (String.startsWith (prefix Insertion))


{-| A piece in parts, by the marks in force on its characters.
-}
cut : Maybe (Array Segment) -> Piece -> List Shown
cut found piece =
    let
        last =
            piece.start.counter + piece.size - 1

        make low high values =
            { position = low - piece.start.counter
            , start = { counter = low, site = piece.start.site }
            , text =
                if low == piece.start.counter && high == last then
                    piece.text

                else
                    String.toList piece.text |> List.drop (low - piece.start.counter) |> List.take (high - low + 1) |> String.fromList
            , size = high - low + 1
            , attributes = piece.attributes
            , proposals = values
            }

        go index at done segments =
            case Array.get index segments of
                Just segment ->
                    if segment.low > last then
                        rest at done

                    else
                        let
                            high =
                                min last segment.high

                            before =
                                if segment.low > at then
                                    make at (segment.low - 1) Dict.empty :: done

                                else
                                    done
                        in
                        go (index + 1) (high + 1) (make (max at segment.low) high segment.values :: before) segments

                Nothing ->
                    rest at done

        rest at done =
            List.reverse
                (if at <= last then
                    make at last Dict.empty :: done

                 else
                    done
                )
    in
    case found of
        Nothing ->
            [ make piece.start.counter last Dict.empty ]

        Just segments ->
            go (firstAt piece.start.counter segments 0 (Array.length segments)) piece.start.counter [] segments


firstAt : Int -> Array Segment -> Int -> Int -> Int
firstAt counter segments low high =
    if low >= high then
        low

    else
        let
            middle =
                (low + high) // 2
        in
        if Maybe.withDefault False (Maybe.map (\segment -> segment.high < counter) (Array.get middle segments)) then
            firstAt counter segments (middle + 1) high

        else
            firstAt counter segments low middle


{-| The parts of a list from `shown` between two positions.
-}
within : { from : Int, to : Int } -> List Shown -> List Shown
within { from, to } =
    List.filterMap
        (\part ->
            let
                low =
                    max from part.position

                high =
                    min to (part.position + part.size)
            in
            if low >= high then
                Nothing

            else if high - low == part.size then
                Just part

            else
                Just
                    { part
                        | position = low
                        , size = high - low
                        , start = advance (low - part.position) part.start
                        , text = String.toList part.text |> List.drop (low - part.position) |> List.take (high - low) |> String.fromList
                    }
        )


{-| The drawing as the editor shows it: a proposed look is drawn along with the
attributes that say it is only proposed.
-}
annotate : Text -> Drawing
annotate doc =
    let
        drawing =
            Text.drawing doc

        marks =
            List.filter (\mark -> String.startsWith "suggest-" mark.name) (Text.marks doc)

        board =
            read marks
    in
    if List.isEmpty marks then
        drawing

    else
        { drawing
            | pieces =
                List.map
                    (\part -> { start = part.start, text = part.text, size = part.size, attributes = dress part.attributes part.proposals })
                    (shown board drawing)
            , ending = dress (plain drawing.ending) board.ending
        }


{-| Attributes with a proposed look applied and what proposes it named.
-}
dress : Attributes -> Dict String String -> Attributes
dress attributes proposals =
    Dict.foldl
        (\name value done ->
            if String.startsWith (prefix Formatting) name then
                Dict.insert name value (Dict.foldl (\each new -> Dict.update each (always new)) done (changeOf value))

            else
                Dict.insert name "on" done
        )
        attributes
        proposals


{-| The same for attributes that the server has worked out, as in an earlier
revision.
-}
dressed : Attributes -> Attributes
dressed attributes =
    dress (plain attributes) (Dict.filter (\name _ -> kindOf name /= Nothing) attributes)
