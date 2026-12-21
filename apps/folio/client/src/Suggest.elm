module Suggest exposing (limit, perform, refusal)

{-| What each editing command means while suggesting: new text arrives marked as
a proposal, and everything else only says what ought to change. Compare Rich,
which makes the same changes outright.

  - Deleting one's own proposed text really deletes it.
  - Text typed beside one's own open suggestion joins it, so that a replaced
    word is one suggestion and not two.
  - Every mark ends on the characters it is about, since the server refuses one
    from a commenter that reaches further.

-}

import Claims exposing (Kind(..), Shown, markName, shown, within)
import Dict exposing (Dict)
import Look exposing (Range, inlineOnly, linkAround, look, paragraphAt, selected)
import Operation exposing (CharId, Operation, advance)
import Rich exposing (Action(..), Edit, Pasted, indentedBy)
import Style exposing (Attributes)
import Suggest.Mark exposing (Author, markAll, markOver, ours)
import Suggest.Restyle exposing (Target(..), breakOf, propose)
import Text exposing (Text)


{-| Stretches of text that one suggestion may cover, as each needs a mark of its
own.
-}
limit : Int
limit =
    3000


{-| Why a change to this range would do nothing, for telling the person.
-}
refusal : Range -> Text -> Maybe String
refusal range doc =
    if isTooMuch range (shown (Claims.read (Text.marks doc)) (Text.drawing doc)) then
        Just "That is too much to suggest at once. Select less of the text."

    else
        Nothing


isTooMuch : Range -> List Shown -> Bool
isTooMuch range parts =
    List.length (within range parts) > limit


perform : Author -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
perform author typing range action doc =
    let
        parts =
            shown (Claims.read (Text.marks doc)) (Text.drawing doc)

        drawing =
            Claims.annotate doc

        inline name value =
            propose author (List.map (\part -> ( Over part, change name value )) (within range parts)) doc

        paragraphs alter =
            propose author
                (List.map (\paragraph -> ( breakOf paragraph parts, alter paragraph.attributes )) (selected range drawing))
                doc

        write pasted =
            insert author typing range pasted parts doc

        unchanged =
            { doc = doc, operations = [], selection = Nothing }
    in
    if isTooMuch range parts then
        unchanged

    else
        case action of
            Insert text ->
                write (Typed text)

            Paste pasted ->
                write (Copied pasted)

            Split ->
                write (Typed "\n")

            Remove ->
                strike author range parts doc |> (\struck -> edit struck range.from)

            Backspace ->
                strike author range parts doc |> (\struck -> edit struck range.from)

            RemoveForward ->
                strike author range parts doc |> (\struck -> edit struck (range.from + struck.left))

            Toggle name ->
                inline name
                    (if Dict.member name (look range drawing).inline then
                        Nothing

                     else
                        Just "on"
                    )

            Set name value ->
                inline name value

            ToggleBlock value ->
                let
                    all =
                        List.all (\each -> Dict.get "block" each.attributes == Just value) (selected range drawing)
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
    { doc : Text, operations : List Operation, left : Int, name : String }


{-| Propose to remove a range. `left` counts the characters still in it.
-}
strike : Author -> Range -> List Shown -> Text -> Struck
strike author range parts doc =
    let
        name =
            nameFor author range parts doc

        ( own, others ) =
            List.partition (isOwnText author) (within range parts)

        ( marked, marking ) =
            others
                |> List.filter (\part -> ours author [ Removal ] [ part ] == Nothing)
                |> List.map (\part -> { first = part.start, size = part.size, value = Just (String.fromInt author.now) })
                |> markAll author (markName Removal name) doc

        ( done, erasing ) =
            Text.erase author.site (List.map (\part -> { start = part.start, length = part.size }) own) marked
    in
    { doc = done, operations = marking ++ erasing, left = List.sum (List.map .size others), name = name }


type Writing
    = Typed String
    | Copied Pasted


type alias Run =
    { text : String, attributes : Attributes }


insert : Author -> Dict String (Maybe String) -> Range -> Writing -> List Shown -> Text -> Edit
insert author typing range writing parts doc =
    let
        struck =
            strike author range parts doc

        at =
            range.from + struck.left

        paragraph =
            paragraphAt range.from (Text.drawing doc)

        runs =
            case writing of
                Typed text ->
                    let
                        look_ =
                            Dict.foldl (\name value -> Dict.update name (always value)) (surrounding range paragraph.start parts) typing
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
                    joinFirst (range.from > paragraph.start) paragraph.attributes pasted.runs

        ( longer, inserting ) =
            Text.splice author.site { position = at, removed = 0, inserted = String.concat (List.map .text runs) } struck.doc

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


scalars : String -> Int
scalars =
    String.foldl (\_ total -> total + 1) 0


{-| Text cut around its line breaks.
-}
pieces : String -> List String
pieces text =
    String.split "\n" text |> List.intersperse "\n" |> List.filter ((/=) "")


{-| The first pasted line continues the paragraph it lands in.
-}
joinFirst : Bool -> Attributes -> List Run -> List Run
joinFirst inside paragraph runs =
    case runs of
        run :: later ->
            if String.contains "\n" run.text then
                { run
                    | attributes =
                        if inside then
                            paragraph

                        else
                            Style.clean run.attributes
                }
                    :: List.map (\each -> { each | attributes = Style.clean each.attributes }) later

            else
                { run | attributes = Style.clean run.attributes } :: joinFirst inside paragraph later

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
