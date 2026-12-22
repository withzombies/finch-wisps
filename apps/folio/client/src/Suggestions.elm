module Suggestions exposing (Suggestion, list, open, path, summary)

{-| Suggestions as the side panel shows them: what each would change, where, and
what people said about it. They are read from the marks on the text, so one is
gone from the list as soon as nothing of it is left.

Two people who suggest a change to the same words have made two suggestions.
Accepting one that removes the words also ends the other.

-}

import Claims exposing (Kind(..))
import Comments exposing (Message)
import Content
import Dict exposing (Dict)
import Json.Decode as Decode
import Notes
import Set
import Text exposing (Drawing, Text)


{-| `looks` are the proposed changes of look, and `cells` says what is added to a
table, if anything. `at` is when it was begun, in
milliseconds since 1970.
-}
type alias Suggestion =
    { id : String
    , site : String
    , position : Int
    , added : String
    , removed : String
    , looks : List ( String, Maybe String )
    , cells : String
    , at : Int
    , replies : List Message
    }


{-| The beginning of the names of its replies.
-}
path : String -> String
path id =
    "suggestion/" ++ id ++ "/reply"


{-| Open suggestions in the order of the text. `drawing` is `doc` as drawn.
-}
list : Drawing -> Text -> List Suggestion
list drawing doc =
    let
        note position text name value =
            case Claims.kindOf name of
                Nothing ->
                    identity

                Just ( kind, id ) ->
                    Dict.update id
                        (\known ->
                            let
                                found =
                                    Maybe.withDefault { id = id, site = Claims.suggester id, position = position, added = "", removed = "", looks = [], cells = "", at = 0, replies = [] } known
                            in
                            Just
                                (case kind of
                                    Insertion ->
                                        { found | added = found.added ++ text }

                                    Removal ->
                                        { found | removed = found.removed ++ text }

                                    Formatting ->
                                        { found | looks = found.looks ++ List.filter (\each -> not (List.member each found.looks)) (Dict.toList (Claims.changeOf value)) }
                                )
                        )

        look piece ( at, found ) =
            ( at + piece.size, Dict.foldl (note at (Notes.words piece.attributes piece.text)) found piece.attributes )

        ( size, inText ) =
            List.foldl look ( 0, Dict.empty ) drawing.pieces

        all =
            Dict.foldl (note size "") inText drawing.ending
    in
    if Dict.isEmpty all then
        []

    else
        let
            began =
                times doc

            breaks =
                List.filter (\piece -> piece.text == "\n") drawing.pieces
                    |> List.filterMap (\{ attributes } -> Dict.get "cell" attributes |> Maybe.andThen Content.address |> Maybe.map (Tuple.pair attributes))

            spoken =
                Comments.messages "suggestion" (Text.records doc)
        in
        Dict.values all
            |> List.map (\each -> { each | cells = newCells each.id breaks, at = Maybe.withDefault 0 (Dict.get each.id began), replies = Maybe.withDefault [] (Dict.get each.id spoken) })
            |> List.sortBy (\each -> ( each.position, each.id ))


{-| Which part of a table is new, given the line breaks that end cells. A cell
that has another line break is not, as someone only made a paragraph in it.
-}
newCells : String -> List ( Dict String String, Content.Address ) -> String
newCells id breaks =
    let
        ( mine, others ) =
            List.partition (Tuple.first >> Dict.member (Claims.markName Insertion id)) breaks
                |> Tuple.mapBoth (List.map Tuple.second) (List.map Tuple.second)

        names field =
            List.map (\each -> ( each.table, field each )) >> Set.fromList

        cellsOf =
            names (\each -> each.row ++ "/" ++ each.column)

        fresh =
            Set.diff (cellsOf mine) (cellsOf others)

        found =
            List.filter (\each -> Set.member ( each.table, each.row ++ "/" ++ each.column ) fresh) mine

        ( rows, columns ) =
            ( Set.size (names .row found), Set.size (names .column found) )

        count number word =
            if number == 1 then
                "a table " ++ word

            else
                String.fromInt number ++ " table " ++ word ++ "s"
    in
    if Set.isEmpty fresh then
        ""

    else if Set.isEmpty (Set.intersect (names .table found) (names .table others)) then
        "a table, " ++ String.fromInt rows ++ " by " ++ String.fromInt columns

    else if Set.isEmpty (Set.intersect (names .row found) (names .row others)) then
        count rows "row"

    else if Set.isEmpty (Set.intersect (names .column found) (names .column others)) then
        count columns "column"

    else
        count (Set.size fresh) "cell"


{-| The names of suggestions that show in a drawing.
-}
open : Drawing -> List String
open drawing =
    (drawing.ending :: List.map .attributes drawing.pieces)
        |> List.concatMap (Dict.keys >> List.filterMap Claims.kindOf >> List.map Tuple.second)
        |> Set.fromList
        |> Set.toList


times : Text -> Dict String Int
times doc =
    let
        time value =
            case String.toInt value of
                Just at ->
                    at

                Nothing ->
                    Result.withDefault 0 (Decode.decodeString (Decode.field "at" Decode.int) value)
    in
    List.foldl
        (\mark found ->
            case ( Claims.kindOf mark.name, mark.value ) of
                ( Just ( _, id ), Just value ) ->
                    -- An undone suggestion comes back without its time.
                    case ( time value, Dict.get id found ) of
                        ( 0, _ ) ->
                            found

                        ( at, Just known ) ->
                            Dict.insert id (min at known) found

                        ( at, Nothing ) ->
                            Dict.insert id at found

                _ ->
                    found
        )
        Dict.empty
        (Text.marks doc)


{-| What accepting it would do, as a few words and the text they are about.
-}
summary : Suggestion -> List ( String, String )
summary suggestion =
    let
        ( gone, looks ) =
            List.partition (Tuple.first >> (==) "gone") suggestion.looks

        words =
            String.replace "￼" "[picture]"

        added =
            if suggestion.cells == "" then
                words suggestion.added

            else
                String.join " " (String.words (words suggestion.added))
    in
    List.map (\( _, what ) -> ( "Delete", "a table" ++ (if what == Just "table" then "" else " " ++ Maybe.withDefault "" what) )) gone
        ++ (if suggestion.cells == "" then
                []

            else
                [ ( "Add", suggestion.cells ) ]
           )
        ++ (case ( words suggestion.removed, added ) of
                ( "", "" ) ->
                    []

                ( "", new ) ->
                    [ ( if suggestion.cells == "" then
                            "Add"

                        else
                            "with"
                      , new
                      )
                    ]

                ( removed, "" ) ->
                    [ ( if List.isEmpty gone then
                            "Delete"

                        else
                            "including"
                      , removed
                      )
                    ]

                ( removed, new ) ->
                    [ ( "Replace", removed ), ( "with", new ) ]
           )
        ++ (if List.isEmpty looks then
                []

            else
                [ ( "Format", String.join ", " (List.map describe looks) ) ]
           )


describe : ( String, Maybe String ) -> String
describe ( name, value ) =
    case ( name, value ) of
        ( "bold", Just _ ) ->
            "bold"

        ( "italic", Just _ ) ->
            "italic"

        ( "underline", Just _ ) ->
            "underline"

        ( "strike", Just _ ) ->
            "strikethrough"

        ( "code", Just _ ) ->
            "code"

        ( "color", Just colour ) ->
            shade colour ++ " text"

        ( "highlight", Just colour ) ->
            shade colour ++ " highlight"

        ( "link", Just address ) ->
            "link to " ++ address

        ( "alt", Just description ) ->
            "described as “" ++ description ++ "”"

        ( "alt", Nothing ) ->
            "no description"

        ( "width", Just width ) ->
            width ++ " pixels wide"

        ( "width", Nothing ) ->
            "the picture's own size"

        ( "head", Just _ ) ->
            "header row"

        ( "head", Nothing ) ->
            "no header row"

        ( "align", Just side ) ->
            "align " ++ shade side

        ( "align", Nothing ) ->
            "align left"

        ( "indent", Just level ) ->
            "indent " ++ level

        ( "indent", Nothing ) ->
            "no indent"

        ( "block", Just block ) ->
            Dict.get block blocks |> Maybe.withDefault block

        ( "block", Nothing ) ->
            "plain paragraph"

        ( "color", Nothing ) ->
            "no text colour"

        ( "strike", Nothing ) ->
            "no strikethrough"

        ( other, Nothing ) ->
            "no " ++ other

        ( other, Just setting ) ->
            other ++ " " ++ setting


shade : String -> String
shade word =
    case word of
        "gray" ->
            "grey"

        "center" ->
            "centre"

        _ ->
            word


blocks : Dict String String
blocks =
    Dict.fromList
        [ ( "h1", "heading 1" ), ( "h2", "heading 2" ), ( "h3", "heading 3" ), ( "quote", "quote" ), ( "bullet", "bulleted list" ), ( "number", "numbered list" ), ( "code", "code block" ) ]
