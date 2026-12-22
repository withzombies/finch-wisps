module Look exposing (Look, Paragraph, Range, attributesAt, inlineOnly, linkAround, look, paragraphAt, paragraphs, selected, with)

{-| Questions about a drawn document: which paragraph is this, and what does the
selection look like. Positions count Unicode scalars.
-}

import Content
import Dict exposing (Dict)
import Style exposing (Attributes)
import Text exposing (Drawing)


{-| `from` is never greater than `to`.
-}
type alias Range =
    { from : Int, to : Int }


{-| How the selection looks, for the toolbar. An attribute is present when all
of the selection has it. `table` is set when it is all in one table, and says
whether that has a header row.
-}
type alias Look =
    { inline : Attributes, paragraph : Attributes, table : Maybe { header : Bool } }


{-| `end` is where the paragraph's line break is, or the end of the document.
-}
type alias Paragraph =
    { start : Int, end : Int, attributes : Attributes }


{-| The attributes of the character at `position`, or none past the end.
-}
attributesAt : Int -> Drawing -> Attributes
attributesAt position drawing =
    let
        go at pieces =
            case pieces of
                piece :: later ->
                    if position < at + piece.size then
                        piece.attributes

                    else
                        go (at + piece.size) later

                [] ->
                    Dict.empty
    in
    go 0 drawing.pieces


paragraphs : Drawing -> List Paragraph
paragraphs drawing =
    let
        look_ attributes char ( at, start, done ) =
            if char == '\n' then
                ( at + 1, at + 1, { start = start, end = at, attributes = paragraphOnly attributes } :: done )

            else
                ( at + 1, start, done )

        ( size, lastStart, found ) =
            List.foldl
                (\piece (( at, start, done ) as state) ->
                    if String.contains "\n" piece.text then
                        String.foldl (look_ piece.attributes) state piece.text

                    else
                        ( at + piece.size, start, done )
                )
                ( 0, 0, [] )
                drawing.pieces
    in
    List.reverse ({ start = lastStart, end = size, attributes = paragraphOnly drawing.ending |> Dict.remove "cell" |> Dict.remove "head" } :: found)


paragraphOnly : Attributes -> Attributes
paragraphOnly =
    Dict.filter (\name _ -> List.member name Style.paragraphNames)


inlineOnly : Attributes -> Attributes
inlineOnly =
    Dict.filter (\name _ -> not (List.member name Style.paragraphNames))


paragraphAt : Int -> Drawing -> Paragraph
paragraphAt position drawing =
    let
        go list =
            case list of
                paragraph :: later ->
                    if position <= paragraph.end || List.isEmpty later then
                        paragraph

                    else
                        go later

                [] ->
                    { start = 0, end = 0, attributes = Dict.empty }
    in
    go (paragraphs drawing)


{-| The paragraphs a selection touches. One that it only reaches the very start
of does not count.
-}
selected : Range -> Drawing -> List Paragraph
selected range drawing =
    paragraphs drawing
        |> List.filter
            (\paragraph ->
                (paragraph.end >= range.from)
                    && (paragraph.start < range.to || (range.from == range.to && paragraph.start == range.to))
            )


look : Range -> Drawing -> Look
look range drawing =
    let
        -- With only a caret, what typing here would look like.
        ( low, high ) =
            if range.to > range.from then
                ( range.from, range.to )

            else if range.from > 0 && not (List.any (\each -> each.start == range.from && each.end > each.start) touched) then
                ( range.from - 1, range.from )

            else
                ( range.from, range.from + 1 )

        touched =
            selected range drawing

        covering =
            List.foldl
                (\piece ( at, found ) ->
                    ( at + piece.size
                    , if at < high && at + piece.size > low then
                        piece.attributes :: found

                      else
                        found
                    )
                )
                ( 0, [] )
                drawing.pieces
                |> Tuple.second
    in
    { inline =
        if range.to > range.from then
            inlineOnly (shared covering)

        else
            -- Nothing typed here would be a picture or the end of a note.
            List.foldl Dict.remove (inlineOnly (shared covering)) [ "image", "alt", "width", "note" ]
    , paragraph = shared (List.map .attributes touched)
    , table =
        case List.map tableOf touched of
            (Just table) :: rest ->
                if List.all ((==) (Just table)) rest then
                    Just { header = List.any (\each -> tableOf each == Just table && Dict.member "head" each.attributes) (paragraphs drawing) }

                else
                    Nothing

            _ ->
                Nothing
    }


tableOf : Paragraph -> Maybe String
tableOf paragraph =
    Dict.get "cell" paragraph.attributes |> Maybe.andThen Content.address |> Maybe.map .table


shared : List Attributes -> Attributes
shared all =
    case all of
        first :: rest ->
            List.foldl (\each common -> Dict.filter (\name value -> Dict.get name each == Just value) common) first rest

        [] ->
            Dict.empty


linkAround : Int -> Drawing -> Maybe Range
linkAround position drawing =
    let
        step piece ( at, found ) =
            let
                stop =
                    at + piece.size
            in
            ( stop
            , case ( Dict.get "link" piece.attributes, found ) of
                ( Just address, Just last ) ->
                    if last.address == address && last.to == at then
                        Just { last | to = stop }

                    else if last.to < position then
                        Just { address = address, from = at, to = stop }

                    else
                        found

                ( Just address, Nothing ) ->
                    Just { address = address, from = at, to = stop }

                ( Nothing, _ ) ->
                    found
            )
    in
    case Tuple.second (List.foldl step ( 0, Nothing ) drawing.pieces) of
        Just found ->
            if found.from <= position && position <= found.to then
                Just { from = found.from, to = found.to }

            else
                Nothing

        Nothing ->
            Nothing


{-| A look with other choices for some inline attributes.
-}
with : Dict String (Maybe String) -> Look -> Look
with choices current =
    { current | inline = Dict.foldl (\name value -> Dict.update name (always value)) current.inline choices }
