module Suggest.Tables exposing (carryOut)

{-| Proposing to change the shape of a table. New cells are line breaks like any
others, claimed as a suggestion. A row or column that should go keeps its line
breaks, which get a proposal that says so. Accepting that sets the usual record,
so a cell that somebody else adds or fills in meanwhile is not lost.
-}

import Claims exposing (Kind(..), Shown, markName, within)
import Dict
import Grid
import Look
import Operation exposing (Change(..), Span)
import Proposed
import Rich exposing (Edit)
import Style
import Suggest.Mark exposing (Author, markAll, ours)
import Suggest.Restyle exposing (Target(..), breakOf, proposeAs)
import TableEdit exposing (Step(..))
import Text exposing (Text)


carryOut : Author -> List Shown -> Step -> Text -> Edit
carryOut author parts step doc =
    let
        name =
            Claims.newName author.site doc
    in
    case step of
        Grow { heads, breaks, caret } ->
            let
                turned =
                    proposeAs name author (List.map (\( position, value ) -> ( breakAt position parts, Dict.singleton "head" value )) heads) doc

                ( grown, growing ) =
                    addBreaks author name breaks turned.doc
            in
            { doc = grown, operations = turned.operations ++ growing, selection = Maybe.map (\at -> { from = at, to = at }) caret }

        Hide _ { lost, kind } ->
            remove author name kind lost parts doc

        Whole grid ->
            remove author name "table" grid.cells parts doc

        Idle ->
            { doc = doc, operations = [], selection = Nothing }


breakAt : Int -> List Shown -> Target
breakAt position =
    breakOf { start = position, end = position, attributes = Dict.empty }


addBreaks : Author -> String -> List ( Int, Style.Attributes ) -> Text -> ( Text, List Operation.Operation )
addBreaks author name breaks doc =
    let
        insert ( position, count ) ( current, done ) =
            Text.splice author.site { position = position, removed = 0, inserted = String.repeat count "\n" } current
                |> Tuple.mapSecond (\operations -> done ++ operations)

        ( longer, inserting ) =
            List.foldl insert ( Text.leap doc, [] ) (TableEdit.breakRuns breaks)

        fresh : List Span
        fresh =
            List.filterMap
                (\op ->
                    case op.change of
                        Insert id _ text ->
                            Just { start = id, length = Operation.scalars text }

                        _ ->
                            Nothing
                )
                inserting

        ( claimed, claiming ) =
            List.map (\{ start, length } -> { first = start, size = length, value = Just (String.fromInt author.now) }) fresh
                |> markAll author (markName Insertion name) longer

        ( styled, styling ) =
            Style.matchWith (Proposed.exactly author.site fresh)
                Style.everyName
                { wanted = TableEdit.placed breaks, ending = Nothing }
                claimed
    in
    if List.isEmpty breaks then
        ( doc, [] )

    else
        ( styled, inserting ++ claiming ++ styling )


{-| Cells that are only a proposal of ours go at once. Of the others the words
are proposed for removal, and each line break says what should go.
-}
remove : Author -> String -> String -> List Grid.Cell -> List Shown -> Text -> Edit
remove author name kind lost parts doc =
    let
        isOwn part =
            ours author [ Insertion ] [ part ] /= Nothing

        address cell =
            ( cell.row, cell.column )

        partsOf cell =
            within { from = cell.paragraph.start, to = cell.paragraph.end + 1 } parts

        -- A cell may have several paragraphs.
        whole =
            List.foldl
                (\cell -> Dict.update (address cell) (\known -> Just (Maybe.withDefault True known && List.all isOwn (partsOf cell))))
                Dict.empty
                lost

        ( mine, others ) =
            List.partition (\cell -> Dict.get (address cell) whole == Just True) lost

        words =
            List.concatMap (\{ paragraph } -> within { from = paragraph.start, to = paragraph.end } parts) others

        ( ownWords, otherWords ) =
            List.partition isOwn words

        proposed =
            proposeAs name author (List.map (\{ paragraph } -> ( breakAt paragraph.end parts, Dict.singleton "gone" (Just kind) )) others) doc

        ( struck, striking ) =
            otherWords
                |> List.filter (\part -> ours author [ Removal ] [ part ] == Nothing)
                |> List.map (\part -> { first = part.start, size = part.size, value = Just (String.fromInt author.now) })
                |> markAll author (markName Removal name) proposed.doc

        ( done, erasing ) =
            Text.erase author.site
                (List.map (\part -> { start = part.start, length = part.size }) (List.concatMap partsOf mine ++ ownWords))
                struck

        start =
            List.head lost |> Maybe.map (.paragraph >> .start) |> Maybe.withDefault 0
    in
    { doc = done
    , operations = proposed.operations ++ striking ++ erasing
    , selection =
        if List.isEmpty mine then
            Nothing

        else
            Just { from = min start (Text.drawing done).size, to = min start (Text.drawing done).size }
    }
