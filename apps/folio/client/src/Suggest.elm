module Suggest exposing (Author, limit, mine, perform, tooMuch)

{-| What each editing command means while suggesting: new text arrives marked as
a proposal, and everything else only says what ought to change. Compare Rich,
which makes the same changes outright.

  - Deleting one's own proposed text really deletes it.
  - Text typed beside one's own open suggestion joins it, so that a replaced
    word is one suggestion and not two.
  - Every mark ends on the characters it is about, since the server refuses one
    from a commenter that reaches further.

-}

import Access exposing (Person)
import Claims exposing (Kind(..), Shown, kindOf, markName, shown, within)
import Dict exposing (Dict)
import Look exposing (Range, inlineOnly, linkAround, look, paragraphAt, selected)
import Operation exposing (CharId, Edge(..), Operation, advance)
import Protocol exposing (Identity)
import Rich exposing (Action(..), Edit, Pasted, indentedBy)
import Style exposing (Attributes)
import Text exposing (Text)


{-| `mine` says whether a suggestion is by the same person, from any tab.
-}
type alias Author =
    { site : String, mine : String -> Bool, now : Int }


{-| Stretches of text that one suggestion may cover, as each needs a mark of its
own.
-}
limit : Int
limit =
    3000


tooMuch : String
tooMuch =
    "That is too much to suggest at once. Select less of the text."


{-| Whether a suggestion is by this person, from any of their tabs.
-}
mine : { a | identity : Maybe Identity, people : Dict String Person } -> String -> Bool
mine session suggestion =
    let
        person site =
            Dict.get site session.people |> Maybe.map .id

        site_ =
            Claims.suggester suggestion
    in
    case session.identity of
        Just { site } ->
            site == site_ || (person site /= Nothing && person site == person site_)

        Nothing ->
            False


perform : Author -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
perform author typing range action doc =
    let
        parts =
            shown (Claims.read (Text.marks doc)) (Text.drawing doc)

        drawing =
            Claims.annotate doc

        inline name value =
            propose author range (List.map (\part -> ( Over part, change name value )) (within range parts)) doc

        paragraphs alter =
            propose author
                range
                (List.map (\paragraph -> ( breakOf paragraph parts, alter paragraph.attributes )) (selected range drawing))
                doc

        write pasted =
            insert author typing range pasted parts doc

        unchanged =
            { doc = doc, operations = [], selection = Nothing }
    in
    if List.length (within range parts) > limit then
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
                            propose author around (List.map (\part -> ( Over part, change "link" address )) (within around parts)) doc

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


{-| Our open suggestion of these kinds among some parts.
-}
ours : Author -> List Kind -> List Shown -> Maybe String
ours author kinds parts =
    parts
        |> List.concatMap (.proposals >> Dict.keys)
        |> List.filterMap kindOf
        |> List.filter (\( kind, suggestion ) -> List.member kind kinds && author.mine suggestion)
        |> List.head
        |> Maybe.map Tuple.second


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


type alias Stretch =
    { first : CharId, size : Int, value : Maybe String }


{-| One mark for each stretch, taking neighbours by id together.
-}
markAll : Author -> String -> Text -> List Stretch -> ( Text, List Operation )
markAll author name doc stretches =
    let
        add next done =
            case done of
                last :: earlier ->
                    if advance last.size last.first == next.first && last.value == next.value then
                        { last | size = last.size + next.size } :: earlier

                    else
                        next :: done

                [] ->
                    [ next ]

        set stretch ( current, operations ) =
            markOver author.site name stretch current |> Tuple.mapSecond (\more -> more :: operations)
    in
    List.foldl add [] stretches
        |> List.foldr set ( doc, [] )
        |> Tuple.mapSecond (List.reverse >> List.concat)


markOver : String -> String -> Stretch -> Text -> ( Text, List Operation )
markOver site name { first, size, value } =
    Text.mark site { from = Before first, to = After (advance (size - 1) first), name = name, value = value }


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


{-| What a change of look is about.
-}
type Target
    = Over Shown
    | Ending


breakOf : Look.Paragraph -> List Shown -> Target
breakOf paragraph parts =
    within { from = paragraph.end, to = paragraph.end + 1 } parts
        |> List.head
        |> Maybe.map Over
        |> Maybe.withDefault Ending


{-| Propose a change of look for each target, adding to what we already propose
there. Asking for the look that is there already takes our proposal back.
-}
propose : Author -> Range -> List ( Target, Claims.Change ) -> Text -> Edit
propose author range targets doc =
    let
        board =
            Claims.read (Text.marks doc)

        covered =
            List.filterMap
                (\( target, _ ) ->
                    case target of
                        Over part ->
                            Just part

                        Ending ->
                            Nothing
                )
                targets

        atEnd =
            { proposals = board.ending, attributes = (Text.drawing doc).ending }

        ending =
            if List.length covered < List.length targets then
                Dict.keys board.ending |> List.filterMap kindOf |> List.map Tuple.second |> List.filter author.mine |> List.head

            else
                Nothing

        name =
            case ( ours author [ Formatting ] covered, ending ) of
                ( Just known, _ ) ->
                    known

                ( Nothing, Just known ) ->
                    known

                ( Nothing, Nothing ) ->
                    ours author [ Insertion ] covered |> Maybe.withDefault (Claims.newName author.site doc)

        mark =
            markName Formatting name

        next place wanted =
            let
                known =
                    Dict.get mark place.proposals |> Maybe.map Claims.changeOf |> Maybe.withDefault Dict.empty

                together =
                    Dict.union wanted known |> Dict.filter (\each value -> Dict.get each place.attributes /= value)
            in
            if together == known then
                Nothing

            else if Dict.isEmpty together then
                Just Nothing

            else
                Just (Just (Claims.encodeChange author.now together))

        ( marked, marking ) =
            targets
                |> List.filterMap
                    (\( target, wanted ) ->
                        case target of
                            Over part ->
                                next { proposals = part.proposals, attributes = part.attributes } wanted
                                    |> Maybe.map (\value -> { first = part.start, size = part.size, value = value })

                            Ending ->
                                Nothing
                    )
                |> markAll author mark doc

        ( done, more ) =
            case List.filterMap (\( target, wanted ) -> if target == Ending then next atEnd wanted else Nothing) targets of
                value :: _ ->
                    Text.mark author.site { from = End, to = End, name = mark, value = value } marked

                [] ->
                    ( marked, [] )
    in
    { doc = done, operations = marking ++ more, selection = Nothing }
