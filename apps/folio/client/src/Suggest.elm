module Suggest exposing (limit, perform, refusal)

{-| What each editing command means while suggesting: new text arrives marked as
a proposal, and everything else only says what ought to change. Compare Rich,
which makes the same changes outright.

  - Deleting one's own proposed text really deletes it.
  - Text typed beside one's own open suggestion joins it, so that a replaced
    word is one suggestion and not two.
  - The words in a cell are like any others, but a line break that ends a cell
    stays. Suggest.Tables proposes changes to the shape of a table.
  - Every mark ends on the characters it is about, since the server refuses one
    from a commenter that reaches further.

-}

import Claims exposing (Kind(..), Shown, markName, shown, within)
import Dict exposing (Dict)
import Grid
import Look exposing (Range, inlineOnly, linkAround, look, paragraphAt, selected)
import Names
import Operation exposing (CharId, Operation, advance, scalars)
import Rich exposing (Action(..), Edit, Pasted, indentedBy)
import Style exposing (Attributes)
import Suggest.Mark exposing (Author, markAll, markOver, ours)
import Suggest.Restyle exposing (Target(..), breakOf, propose)
import Suggest.Tables
import TableEdit
import Tables
import Text exposing (Text)


{-| Stretches of text that one suggestion may cover, as each needs a mark of its
own.
-}
limit : Int
limit =
    3000


{-| Why a command would do nothing, for telling the person.
-}
refusal : Range -> Action -> Text -> Maybe String
refusal range action doc =
    if isTooMuch (reach range action doc) (shown (Claims.read (Text.marks doc)) (Text.drawing doc)) then
        Just "That is too much to suggest at once. Select less of the text."

    else
        Nothing


isTooMuch : Range -> List Shown -> Bool
isTooMuch range parts =
    List.length (within range parts) > limit


{-| Deleting part of a table may concern all of it.
-}
reach : Range -> Action -> Text -> Range
reach range action doc =
    case ( action, Grid.at range.from doc ) of
        ( Table _, Just grid ) ->
            { from = grid.start, to = grid.end }

        _ ->
            range


{-| The parts of a selection that a command is about: the chosen cells of a
table, or everything between the line breaks that keep cells apart.
-}
stretches : Range -> Text -> List Range
stretches range doc =
    case Grid.at range.from doc |> Maybe.andThen (\grid -> Maybe.map (Grid.ranges grid) (Grid.picked range grid)) of
        Just ((_ :: _ :: _) as cells) ->
            if apart range doc == [] then
                [ range ]

            else
                cells

        _ ->
            List.foldl
                (\position ( from, done ) -> ( position + 1, { from = from, to = position } :: done ))
                ( range.from, [] )
                (apart range doc)
                |> (\( from, done ) -> List.reverse ({ from = min from range.to, to = range.to } :: done))


{-| The line breaks in a range that have another cell, or a table, after them.
-}
apart : Range -> Text -> List Int
apart range doc =
    let
        paragraphs =
            Look.paragraphs (Text.drawing doc)

        cell paragraph =
            Dict.get "cell" paragraph.attributes
    in
    List.map2 Tuple.pair paragraphs (List.drop 1 paragraphs)
        |> List.filter (\( one, next ) -> one.end >= range.from && one.end < range.to && cell one /= cell next)
        |> List.map (Tuple.first >> .end)


perform : Author -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
perform author typing range action doc =
    let
        parts =
            shown (Claims.read (Text.marks doc)) (Text.drawing doc)

        drawing =
            Claims.annotate doc

        ranges =
            stretches range doc

        inline name value =
            propose author (List.map (\part -> ( Over part, change name value )) (inside ranges parts)) doc

        paragraphs alter =
            propose author
                (List.map (\paragraph -> ( breakOf paragraph parts, alter paragraph.attributes )) (List.concatMap (\each -> selected each drawing) ranges))
                doc

        write pasted =
            insert author typing range ranges pasted parts doc

        shape step =
            Suggest.Tables.carryOut author parts step doc

        unchanged =
            { doc = doc, operations = [], selection = Nothing }
    in
    if isTooMuch (reach range action doc) parts then
        unchanged

    else
        case action of
            Insert text ->
                write (Typed text)

            Paste pasted ->
                write (Copied pasted)

            -- Notes.prepare turns this into something to paste.
            InsertNote _ ->
                unchanged

            Drop pasted ->
                write (Copied pasted) |> (\dropped -> { dropped | selection = Nothing })

            Split ->
                write (Typed "\n")

            Remove ->
                strike author range ranges parts doc |> (\struck -> edit struck range.from)

            Backspace ->
                strike author range ranges parts doc |> (\struck -> edit struck range.from)

            RemoveForward ->
                strike author range ranges parts doc |> (\struck -> edit struck struck.at)

            Toggle name ->
                inline name
                    (if List.all (\each -> Dict.member name (look each drawing).inline) (written ranges) then
                        Nothing

                     else
                        Just "on"
                    )

            Set name value ->
                inline name value

            ToggleBlock value ->
                let
                    all =
                        List.all (\each -> Dict.get "block" each.attributes == Just value) (List.concatMap (\each -> selected each drawing) ranges)
                in
                paragraphs
                    (\_ ->
                        change "block"
                            (if all then
                                Nothing

                             else
                                Just value
                            )
                    )

            SetBlock name value ->
                paragraphs (\_ -> change name value)

            Indent by ->
                paragraphs (\attributes -> change "indent" (Dict.get "indent" (indentedBy by attributes)))

            SetLink address ->
                if range.to > range.from then
                    inline "link" address

                else
                    case ( linkAround range.from drawing, address ) of
                        ( Just around, _ ) ->
                            propose author (List.map (\part -> ( Over part, change "link" address )) (within around parts)) doc

                        ( Nothing, Just new ) ->
                            write (Copied { runs = [ { text = new, attributes = Dict.singleton "link" new } ], ending = Dict.empty })

                        ( Nothing, Nothing ) ->
                            unchanged

            SetPicture { alt, width } ->
                inside ranges parts
                    |> List.filter (.attributes >> Dict.member "image")
                    |> List.map (\part -> ( Over part, Dict.fromList [ ( "alt", alt ), ( "width", width ) ] ))
                    |> (\targets -> propose author targets doc)

            InsertTable size ->
                shape (TableEdit.planInsert author.site range size doc)

            Table command ->
                shape (TableEdit.plan author.site range command doc)

            FillCell mark ->
                shape (TableEdit.planFill range.from mark doc)


inside : List Range -> List Shown -> List Shown
inside ranges parts =
    List.concatMap (\range -> within range parts) ranges


{-| The ranges with anything in them, or all when none has.
-}
written : List Range -> List Range
written ranges =
    case List.filter (\range -> range.to > range.from) ranges of
        [] ->
            ranges

        found ->
            found


edit : { a | doc : Text, operations : List Operation } -> Int -> Edit
edit { doc, operations } position =
    { doc = doc, operations = operations, selection = Just { from = position, to = position } }


change : String -> Maybe String -> Claims.Change
change =
    Dict.singleton


isOwnText : Author -> Shown -> Bool
isOwnText author part =
    ours author [ Insertion ] [ part ] /= Nothing


{-| The suggestion that a change to `range` belongs to: ours if it touches one.
-}
nameFor : Author -> Range -> List Shown -> Text -> String
nameFor author range parts doc =
    ours author [ Insertion, Removal ] (within { from = range.from - 1, to = range.to + 1 } parts)
        |> Maybe.withDefault (Claims.newName author.site doc)


type alias Struck =
    { doc : Text, operations : List Operation, at : Int, name : String }


{-| Propose to remove a selection. Text to replace it goes `at` the end of the
first of its ranges.
-}
strike : Author -> Range -> List Range -> List Shown -> Text -> Struck
strike author range ranges parts doc =
    let
        name =
            nameFor author range parts doc

        ( own, others ) =
            List.partition (isOwnText author) (inside ranges parts)

        first =
            List.head ranges |> Maybe.withDefault range

        gone =
            List.filter (isOwnText author) (within first parts) |> List.map .size |> List.sum

        ( marked, marking ) =
            others
                |> List.filter (\part -> ours author [ Removal ] [ part ] == Nothing)
                |> List.map (\part -> { first = part.start, size = part.size, value = Just (String.fromInt author.now) })
                |> markAll author (markName Removal name) doc

        ( done, erasing ) =
            Text.erase author.site (List.map (\part -> { start = part.start, length = part.size }) own) marked
    in
    { doc = done, operations = marking ++ erasing, at = first.to - gone, name = name }


type Writing
    = Typed String
    | Copied Pasted


type alias Run =
    { text : String, attributes : Attributes }


insert : Author -> Dict String (Maybe String) -> Range -> List Range -> Writing -> List Shown -> Text -> Edit
insert author typing range ranges writing parts doc =
    let
        struck =
            strike author range ranges parts doc

        at =
            struck.at

        -- Of several cells the first is written in, wherever the selection began.
        first_ =
            List.head ranges |> Maybe.withDefault range

        paragraph =
            paragraphAt first_.from (Text.drawing doc)

        runs =
            case writing of
                Typed text ->
                    let
                        look_ =
                            Dict.foldl (\name value -> Dict.update name (always value)) (surrounding first_ paragraph.start parts) typing
                    in
                    List.map
                        (\piece ->
                            { text = piece
                            , attributes =
                                if piece == "\n" then
                                    paragraph.attributes

                                else
                                    look_
                            }
                        )
                        (pieces text)

                Copied pasted ->
                    -- Words to be replaced are still there, before `at`.
                    Tables.fitted (Names.make author.site doc) paragraph at pasted
                        |> .runs
                        |> List.map honest
                        |> joinFirst (first_.from > paragraph.start) paragraph.attributes

        ( longer, inserting ) =
            Text.splice author.site
                { position = at, removed = 0, inserted = String.concat (List.map .text runs) }
                (if List.any (.attributes >> Dict.member "cell") runs then
                    Text.leap struck.doc

                 else
                    struck.doc
                )

        size =
            List.sum (List.map (.text >> scalars) runs)
    in
    case List.map .change inserting of
        [ Operation.Insert first _ _ ] ->
            let
                ( claimed, claiming ) =
                    markOver author.site
                        (markName Insertion struck.name)
                        { first = first, size = size, value = Just (String.fromInt author.now) }
                        longer

                ( styled, styling ) =
                    dress author first (Look.attributesAt at (Text.drawing claimed)) runs claimed
            in
            { doc = styled
            , operations = struck.operations ++ inserting ++ claiming ++ styling
            , selection = Just { from = at + size, to = at + size }
            }

        _ ->
            edit struck at


{-| Text cut around its line breaks.
-}
pieces : String -> List String
pieces text =
    String.split "\n" text |> List.intersperse "\n" |> List.filter ((/=) "")


{-| Only the character for a picture or the end of a note is one, and only when it
says which.
-}
honest : Run -> Run
honest run =
    if (Dict.member "image" run.attributes || Dict.member "note" run.attributes) && String.replace "￼" "" run.text == "" then
        run

    else
        { text = String.replace "￼" "" run.text, attributes = Dict.filter (\name _ -> not (List.member name [ "image", "alt", "width", "note" ])) run.attributes }


{-| The first pasted line continues the paragraph it lands in.
-}
joinFirst : Bool -> Attributes -> List Run -> List Run
joinFirst inside_ paragraph runs =
    let
        -- Every new line stays in the cell it was pasted into.
        inCell run =
            if run.text == "\n" then
                Dict.union (Dict.filter (\name _ -> Style.isContent name) paragraph) (Style.clean run.attributes)

            else
                Style.clean run.attributes
    in
    case runs of
        run :: later ->
            if String.contains "\n" run.text then
                { run
                    | attributes =
                        if inside_ then
                            paragraph

                        else
                            inCell run
                }
                    :: List.map (\each -> { each | attributes = inCell each }) later

            else
                { run | attributes = Style.clean run.attributes } :: joinFirst inside_ paragraph later

        [] ->
            []


{-| What typing here should look like. Marks that end on their last character do
not grow, so each new letter has to be given the look of the one before.
-}
surrounding : Range -> Int -> List Shown -> Attributes
surrounding range paragraphStart parts =
    let
        lookAt position =
            within { from = position, to = position + 1 } parts |> List.head
    in
    (if range.to > range.from then
        lookAt range.from

     else if range.from > paragraphStart then
        lookAt (range.from - 1)

     else
        case lookAt range.from of
            Just next ->
                if String.startsWith "\n" next.text then
                    Nothing

                else
                    Just next

            Nothing ->
                Nothing
    )
        |> Maybe.map (.attributes >> inlineOnly >> Dict.filter (\name _ -> Style.grows name))
        |> Maybe.withDefault Dict.empty


{-| Give the text we have just inserted its look.
-}
dress : Author -> CharId -> Attributes -> List Run -> Text -> ( Text, List Operation )
dress author first natural runs doc =
    let
        names run =
            if run.text == "\n" then
                Style.paragraphNames

            else
                Style.inlineNames

        wear run ( id, state ) =
            let
                size =
                    scalars run.text

                set name ( current, done ) =
                    if Dict.get name run.attributes == Dict.get name natural then
                        ( current, done )

                    else
                        markOver author.site name { first = id, size = size, value = Dict.get name run.attributes } current
                            |> Tuple.mapSecond (\more -> done ++ more)
            in
            ( advance size id, List.foldl set state (names run) )
    in
    List.foldl wear ( first, ( doc, [] ) ) runs |> Tuple.second
