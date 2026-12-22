module Notes exposing (Note, notes, prepare, quote, words)

{-| Footnotes and endnotes. The words of a note stand in the text itself, where its number is
shown, between two characters that carry the attribute `note`: "name/open", or
"name/end" for an endnote, and "name/close". So a note goes wherever its sentence goes, and is edited, merged
and undone like any other text. The page shows the number in its place and the
words at the end.

The rule for which marks go together is in src/model/layout.finch. The page follows it
in editor/notes.js, and the three must agree.

A note has no line breaks, since those would end the paragraph around it. U+2028
parts its own paragraphs. `prepare` keeps commands from cutting a note in two.

-}

import Dict exposing (Dict)
import Look exposing (Range)
import Names
import Operation exposing (scalars)
import Rich exposing (Action(..), Pasted)
import Text exposing (Drawing, Text)


{-| From before the opening mark to after the closing one.
-}
type alias Note =
    { from : Int, to : Int }


mark : Dict String String -> Maybe ( String, Bool )
mark attributes =
    case Dict.get "note" attributes |> Maybe.map (String.split "/") of
        Just [ name, "open" ] ->
            Just ( name, True )

        Just [ name, "end" ] ->
            Just ( name, True )

        Just [ name, "close" ] ->
            Just ( name, False )

        _ ->
            Nothing


notes : Drawing -> List Note
notes drawing =
    let
        step end char state =
            case ( char, end ) of
                ( '\n', _ ) ->
                    { state | at = state.at + 1, open = Nothing }

                ( '￼', Just ( name, True ) ) ->
                    { state | at = state.at + 1, open = Just ( name, state.at ) }

                ( '￼', Just ( name, False ) ) ->
                    case state.open of
                        Just ( known, from ) ->
                            if known == name then
                                { at = state.at + 1, open = Nothing, found = { from = from, to = state.at + 1 } :: state.found }

                            else
                                { state | at = state.at + 1 }

                        Nothing ->
                            { state | at = state.at + 1 }

                _ ->
                    { state | at = state.at + 1 }

        look piece state =
            if mark piece.attributes == Nothing && (state.open == Nothing || not (String.contains "\n" piece.text)) then
                { state | at = state.at + piece.size }

            else
                String.foldl (step (mark piece.attributes)) state piece.text
    in
    List.foldl look { at = 0, open = Nothing, found = [] } drawing.pieces
        |> .found
        |> List.reverse


{-| A command and what it is about, so that no note is cut in two. What reaches
into a note from outside takes in all of it. A line break in a note becomes one of
its own, and whatever else would go there goes after it. `back` is how far
before the end of what was put in the caret belongs.
-}
prepare : String -> Range -> Action -> Text -> { range : Range, action : Action, back : Int }
prepare site range action doc =
    let
        all =
            notes (Text.drawing doc)

        inside =
            List.filter (\note -> range.from > note.from && range.to < note.to) all |> List.head

        widened =
            List.foldl
                (\note { from, to } ->
                    { from =
                        if note.from < from && from < note.to then
                            note.from

                        else
                            from
                    , to =
                        if note.from < to && to < note.to then
                            note.to

                        else
                            to
                    }
                )
                range
                all

        after note =
            { range = { from = note.to, to = note.to }, action = action, back = 0 }

        within changed =
            { range = range, action = changed, back = 0 }
    in
    case ( inside, action ) of
        ( Just _, Insert text ) ->
            within (Insert (inNote text))

        ( Just _, Paste pasted ) ->
            within (Paste (flat pasted))

        ( Just _, Drop pasted ) ->
            within (Drop (flat pasted))

        ( Just note, InsertNote kind ) ->
            -- There are no notes on notes. The next one follows this one.
            { range = { from = note.to, to = note.to }, action = Paste (blank kind (Names.make site doc)), back = 1 }

        ( Just _, Split ) ->
            within (Insert (inNote "\n"))

        ( Just note, InsertTable _ ) ->
            after note

        ( Just _, _ ) ->
            within action

        ( Nothing, InsertNote kind ) ->
            { range = { from = widened.to, to = widened.to }, action = Paste (blank kind (Names.make site doc)), back = 1 }

        ( Nothing, _ ) ->
            { range = widened, action = action, back = 0 }


blank : { atEnd : Bool } -> Names.Names -> Pasted
blank { atEnd } names =
    let
        name =
            names.tail 0

        end side =
            { text = "￼", attributes = Dict.singleton "note" (name ++ side) }
    in
    { runs =
        [ end
            (if atEnd then
                "/end"

             else
                "/open"
            )
        , end "/close"
        ]
    , ending = Dict.empty
    }


inNote : String -> String
inNote =
    String.replace "\n" "\u{2028}"


{-| Pasted text for the inside of a note.
-}
flat : Pasted -> Pasted
flat pasted =
    { runs =
        List.filter (.attributes >> mark >> (==) Nothing) pasted.runs
            |> List.map
                (\run ->
                    if String.contains "\n" run.text then
                        { text = inNote run.text, attributes = Dict.empty }

                    else
                        run
                )
            |> List.filter (.text >> scalars >> (/=) 0)
    , ending = Dict.empty
    }


{-| The beginning of what is between two places, to be quoted.
-}
quote : Int -> Int -> Text -> String
quote from to doc =
    let
        end =
            min to (from + 400)

        part ( start, piece ) =
            if start >= end || start + piece.size <= from then
                ""

            else
                Text.slice (max from start) (min end (start + piece.size) - max from start) doc
                    |> words piece.attributes
    in
    (Text.drawing doc).pieces
        |> List.foldl (\piece ( at, found ) -> ( at + piece.size, part ( at, piece ) :: found )) ( 0, [] )
        |> Tuple.second
        |> List.reverse
        |> String.concat


{-| Text as it is quoted elsewhere, with a note in brackets.
-}
words : Dict String String -> String -> String
words attributes given =
    let
        text =
            String.replace "\u{2028}" " ¶ " given
    in
    case mark attributes of
        Just ( _, True ) ->
            String.replace "￼" " [" text

        Just ( _, False ) ->
            String.replace "￼" "]" text

        Nothing ->
            text
