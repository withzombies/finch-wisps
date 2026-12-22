module Style exposing (Attributes, Wanted, clean, colours, everyName, grows, inlineNames, isComment, isContent, match, matchWith, paragraphNames)

{-| The attributes the editor understands, and how to change a stretch of text
from the attributes it has to the ones it should have.
-}

import Content
import Dict exposing (Dict)
import Link
import Operation exposing (Operation)
import Text exposing (Drawing, Text)


type alias Attributes =
    Dict String String


{-| What a stretch of visible characters should look like.
-}
type alias Wanted =
    { position : Int, size : Int, attributes : Attributes }


inlineNames : List String
inlineNames =
    [ "bold", "italic", "underline", "strike", "code", "color", "highlight", "link", "image", "alt", "width", "note" ]


{-| These count only on the line break that ends a paragraph.
-}
paragraphNames : List String
paragraphNames =
    [ "block", "align", "indent", "cell", "head" ]


everyName : List String
everyName =
    inlineNames ++ paragraphNames


colours : List String
colours =
    [ "red", "orange", "green", "blue", "purple", "gray" ]


{-| Whether an attribute says what is there, a picture, a note or a cell, and not how it
looks.
-}
isContent : String -> Bool
isContent name =
    List.member name [ "image", "alt", "width", "note", "cell", "head" ]


isComment : String -> Bool
isComment =
    String.startsWith "comment:"


{-| Whether text typed at the end of the attribute joins it.
-}
grows : String -> Bool
grows name =
    not (List.member name [ "link", "image", "alt", "width", "note" ]) && not (List.member name paragraphNames) && not (isComment name)


{-| Drop everything the editor would not have produced itself.
-}
clean : Attributes -> Attributes
clean =
    Dict.filter
        (\name value ->
            case name of
                "link" ->
                    Link.safe value /= Nothing

                "color" ->
                    List.member value colours

                "highlight" ->
                    List.member value colours

                "block" ->
                    List.member value [ "h1", "h2", "h3", "quote", "bullet", "number", "code" ]

                "align" ->
                    List.member value [ "center", "right", "justify" ]

                "indent" ->
                    List.member value (List.map String.fromInt (List.range 1 8))

                "image" ->
                    Content.picture value /= Nothing

                "alt" ->
                    String.length value <= 500 && not (String.contains "\n" value)

                "width" ->
                    Content.isWidth value

                "note" ->
                    Content.isNoteEnd value

                "cell" ->
                    Content.address value /= Nothing

                _ ->
                    List.member name ("head" :: inlineNames) && value == "on"
        )


type alias Cell =
    { from : Int, to : Int, has : Attributes, wants : Attributes }


{-| Change only what differs from `wanted`, a list in document order. `ending`
is for the last paragraph, when it matters. Attributes not in `names` are left
alone.
-}
match : String -> List String -> { wanted : List Wanted, ending : Maybe Attributes } -> Text -> ( Text, List Operation )
match site =
    matchWith (\change -> Text.format site { position = change.from, count = change.to - change.from, name = change.name, value = change.value, grows = grows change.name })


{-| As `match`, with the caller deciding how to set an attribute.
-}
matchWith : (Difference -> Text -> ( Text, List Operation )) -> List String -> { wanted : List Wanted, ending : Maybe Attributes } -> Text -> ( Text, List Operation )
matchWith put names { wanted, ending } doc =
    let
        drawing =
            Text.drawing doc

        cells =
            overlay drawing.pieces 0 wanted []

        inline =
            List.filter (\name -> not (List.member name paragraphNames)) names

        paragraph =
            List.filter (\name -> List.member name paragraphNames) names

        breaks =
            if List.isEmpty paragraph then
                []

            else
                breakCells (lineBreaks drawing) cells []

        last =
            case ending of
                Just attributes ->
                    [ { from = drawing.size, to = drawing.size + 1, has = drawing.ending, wants = attributes } ]

                Nothing ->
                    []

        changes =
            List.concatMap (\name -> differences name cells) inline
                ++ List.concatMap (\name -> differences name (breaks ++ last)) paragraph

        set change ( current, done ) =
            let
                ( next, operations ) =
                    put change current
            in
            ( next, done ++ operations )
    in
    List.foldl set ( doc, [] ) changes


overlay : List { a | size : Int, attributes : Attributes } -> Int -> List Wanted -> List Cell -> List Cell
overlay pieces at wanted done =
    case ( pieces, wanted ) of
        ( piece :: laterPieces, want :: laterWanted ) ->
            let
                from =
                    max at want.position

                to =
                    min (at + piece.size) (want.position + want.size)

                cells =
                    if to > from then
                        { from = from, to = to, has = piece.attributes, wants = want.attributes } :: done

                    else
                        done
            in
            if at + piece.size <= want.position + want.size then
                overlay laterPieces (at + piece.size) wanted cells

            else
                overlay pieces at laterWanted cells

        _ ->
            List.reverse done


{-| The part of each cell that is a line break.
-}
breakCells : List Int -> List Cell -> List Cell -> List Cell
breakCells breaks cells done =
    case ( breaks, cells ) of
        ( position :: laterBreaks, cell :: laterCells ) ->
            if position < cell.from then
                breakCells laterBreaks cells done

            else if position < cell.to then
                breakCells laterBreaks cells ({ cell | from = position, to = position + 1 } :: done)

            else
                breakCells breaks laterCells done

        _ ->
            List.reverse done


lineBreaks : Drawing -> List Int
lineBreaks drawing =
    let
        look char ( at, found ) =
            ( at + 1
            , if char == '\n' then
                at :: found

              else
                found
            )
    in
    List.foldl (\piece state -> String.foldl look state piece.text) ( 0, [] ) drawing.pieces
        |> Tuple.second
        |> List.reverse


type alias Difference =
    { name : String, from : Int, to : Int, value : Maybe String }


differences : String -> List Cell -> List Difference
differences name cells =
    let
        step cell done =
            let
                value =
                    Dict.get name cell.wants
            in
            if Dict.get name cell.has == value then
                done

            else
                case done of
                    last :: earlier ->
                        if last.to == cell.from && last.value == value then
                            { last | to = cell.to } :: earlier

                        else
                            { name = name, from = cell.from, to = cell.to, value = value } :: done

                    [] ->
                        [ { name = name, from = cell.from, to = cell.to, value = value } ]
    in
    List.reverse (List.foldl step [] cells)
