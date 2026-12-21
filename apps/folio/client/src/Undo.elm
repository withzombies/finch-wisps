module Undo exposing (By, Reversal, Undo, canRedo, canUndo, empty, record, redo, redoAs, undo, undoAs)

{-| Undo that reverses only this person's own changes. A step remembers which
characters and marks it made, never a position or an old copy of the text, so
it still means the same thing after other people have edited around it.

Nothing is ever taken back from a merged document. Reversing a step is itself
an ordinary edit: inserted characters are deleted, deleted ones return as
copies, and new marks give the text the look it would have had without the
marks that were cancelled. Suggestions are marks too: a returned proposal is a
proposal still, and undoing an acceptance makes the text one again.

-}

import Claims
import Copies exposing (Copy, buried, expand, overlap, visible)
import Dict
import Look exposing (Range)
import Operation exposing (Change(..), CharId, Edge(..), Operation, Span, advance)
import Proposed
import Set exposing (Set)
import Style
import Text exposing (Text)
import Text.Block as Block


{-| To reverse a step, delete `erase`, bring back `return` and cancel `marks`,
or revive them when redoing. `flags` are records about removed rows, which are
set or not, so the reverse of each is the other.
-}
type alias Step =
    { erase : List Span, return : List Span, marks : List CharId, flags : List ( String, Bool ), last : Last, at : Float }


{-| What a following keystroke may be joined to.
-}
type Last
    = Typed CharId
    | Erased
    | Other


{-| `cancelled` marks are undone ones and `patches` are the marks undo set to
hide them. Leaving both out shows how the text ought to look. `copies` lists
returned characters, oldest first.
-}
type alias State =
    { past : List Step, future : List Step, cancelled : Marks, patches : Marks, copies : List Copy }


type alias Marks =
    Set ( Int, String )


type Undo
    = Undo State


{-| Who is going back. `strictly` is for someone who may only suggest: nothing
they do may touch other text, not even with the edge of a mark, and what others
have accepted stays. `mine` says whether a suggestion is theirs.
-}
type alias By =
    { site : String, strictly : Bool, mine : String -> Bool }


type alias Reversal =
    { doc : Text, operations : List Operation, undo : Undo, selection : Maybe Range }


empty : Undo
empty =
    Undo { past = [], future = [], cancelled = Set.empty, patches = Set.empty, copies = [] }


canUndo : Undo -> Bool
canUndo (Undo { past }) =
    not (List.isEmpty past)


canRedo : Undo -> Bool
canRedo (Undo { future }) =
    not (List.isEmpty future)


{-| Remember an edit made at a time in milliseconds. Quick typing becomes one
step.
-}
record : Float -> List Operation -> Undo -> Undo
record at operations (Undo state) =
    let
        step =
            stepOf at operations
    in
    if isEmpty step then
        Undo state

    else
        Undo
            { state
                | future = []
                , past =
                    case state.past of
                        previous :: earlier ->
                            case joined previous step operations of
                                Just both ->
                                    both :: earlier

                                Nothing ->
                                    step :: List.take 499 state.past

                        [] ->
                            [ step ]
            }


isEmpty : Step -> Bool
isEmpty step =
    List.isEmpty step.erase && List.isEmpty step.return && List.isEmpty step.marks && List.isEmpty step.flags


stepOf : Float -> List Operation -> Step
stepOf at operations =
    let
        add op step =
            case op.change of
                Insert id _ text ->
                    { step | erase = { start = id, length = scalars text } :: step.erase }

                Delete spans ->
                    { step | return = step.return ++ spans }

                SetMark mark ->
                    if Style.isComment mark.name then
                        step

                    else
                        { step | marks = mark.id :: step.marks }

                Put _ name value ->
                    if String.startsWith "table/" name then
                        { step | flags = ( name, value /= Nothing ) :: step.flags }

                    else
                        step

        last =
            case essence operations of
                [ op ] ->
                    case op.change of
                        Insert id _ text ->
                            if String.contains "\n" text then
                                Other

                            else
                                Typed (advance (scalars text - 1) id)

                        Delete [ _ ] ->
                            Erased

                        SetMark mark ->
                            if String.startsWith "suggest-delete:" mark.name then
                                Erased

                            else
                                Other

                        _ ->
                            Other

                _ ->
                    Other
    in
    List.foldl add { erase = [], return = [], marks = [], flags = [], last = last, at = at } operations


{-| A keystroke without the marks that make it a suggestion, so that suggested
typing is undone in the same steps as any other.
-}
essence : List Operation -> List Operation
essence operations =
    case operations of
        first :: (next :: _) ->
            case ( first.change, next.change ) of
                ( Insert _ _ _, SetMark mark ) ->
                    if String.startsWith "suggest-insert:" mark.name then
                        [ first ]

                    else
                        operations

                _ ->
                    operations

        _ ->
            operations


joined : Step -> Step -> List Operation -> Maybe Step
joined previous step operations =
    let
        both =
            { step
                | erase = joinSpans step.erase previous.erase
                , return = previous.return ++ step.return
                , marks = step.marks ++ previous.marks
                , flags = step.flags ++ previous.flags
            }

        follows =
            case ( previous.last, step.last, List.map .change (essence operations) ) of
                ( Typed id, Typed _, [ Insert _ after _ ] ) ->
                    after == Just id

                ( Erased, Erased, _ ) ->
                    True

                _ ->
                    False
    in
    if follows && step.at - previous.at < 1000 then
        Just both

    else
        Nothing


joinSpans : List Span -> List Span -> List Span
joinSpans new old =
    case ( new, old ) of
        ( [ next ], last :: earlier ) ->
            if advance last.length last.start == next.start then
                { last | length = last.length + next.length } :: earlier

            else
                next :: old

        _ ->
            new ++ old


scalars : String -> Int
scalars =
    String.foldl (\_ total -> total + 1) 0


undo : String -> Undo -> Text -> Maybe Reversal
undo =
    undoAs << anEditor


redo : String -> Undo -> Text -> Maybe Reversal
redo =
    redoAs << anEditor


anEditor : String -> By
anEditor site =
    { site = site, strictly = False, mine = always False }


undoAs : By -> Undo -> Text -> Maybe Reversal
undoAs by (Undo state) doc =
    case state.past of
        step :: earlier ->
            let
                ( back, reversed ) =
                    reverse by step { state | past = earlier, cancelled = Set.union state.cancelled (ids step.marks) } doc
            in
            Just (finish (\next -> { next | future = back :: next.future }) reversed)

        [] ->
            Nothing


redoAs : By -> Undo -> Text -> Maybe Reversal
redoAs by (Undo state) doc =
    case state.future of
        step :: later ->
            let
                ( back, reversed ) =
                    reverse by step { state | future = later, cancelled = Set.diff state.cancelled (ids step.marks) } doc
            in
            Just (finish (\next -> { next | past = back :: next.past }) reversed)

        [] ->
            Nothing


type alias Work =
    { doc : Text, operations : List Operation, state : State, selection : Maybe Range }


finish : (State -> State) -> Work -> Reversal
finish push work =
    { doc = work.doc, operations = work.operations, undo = Undo (push work.state), selection = work.selection }


ids : List CharId -> Marks
ids list =
    Set.fromList (List.map key list)


key : CharId -> ( Int, String )
key id =
    ( id.counter, id.site )


reverse : By -> Step -> State -> Text -> ( Step, Work )
reverse by step state doc =
    let
        found =
            visible (expand state.copies step.erase) (Text.blocks doc)

        gone =
            if by.strictly then
                Proposed.stillProposed by.mine doc found

            else
                found

        ( erased, erasing ) =
            Text.erase by.site gone doc

        returned =
            List.foldl (return by.site)
                { doc = erased, operations = erasing, state = state, selection = Nothing }
                (buried step.return (Text.blocks erased))

        fresh =
            List.drop (List.length state.copies) returned.state.copies
                |> List.map (\copy -> { start = copy.new, length = copy.old.length })

        ( styled, styling ) =
            if List.isEmpty step.marks && List.isEmpty step.return then
                ( returned.doc, [] )

            else
                patch by fresh returned.state returned.doc |> restate by fresh returned.state

        ( flagged, flagging ) =
            List.foldl (turn by.site)
                ( styled, [] )
                (if by.strictly then
                    []

                 else
                    step.flags
                )

        next =
            returned.state
    in
    ( { erase = step.return, return = gone, marks = step.marks, flags = List.map (Tuple.mapSecond not) step.flags, last = Other, at = 0 }
    , { doc = flagged
      , operations = returned.operations ++ styling ++ flagging
      , state = { next | patches = Set.union next.patches (ids (List.filterMap markOf styling)) }
      , selection =
            case ( returned.selection, gone ) of
                ( Nothing, first :: _ ) ->
                    let
                        position =
                            Text.positionOf (Before first.start) styled
                    in
                    Just { from = position, to = position }

                _ ->
                    returned.selection
      }
    )


turn : String -> ( String, Bool ) -> ( Text, List Operation ) -> ( Text, List Operation )
turn site ( name, wasSet ) ( doc, done ) =
    if List.any (.key >> (==) name) (Text.entries name doc) == wasSet then
        Text.put site
            name
            (if wasSet then
                Nothing

             else
                Just "yes"
            )
            doc
            |> Tuple.mapSecond (\operations -> done ++ operations)

    else
        ( doc, done )


markOf : Operation -> Maybe CharId
markOf op =
    case op.change of
        SetMark mark ->
            Just mark.id

        _ ->
            Nothing


{-| A deleted character cannot return itself, so a copy goes where it was.
-}
return : String -> { start : CharId, text : String, size : Int } -> Work -> Work
return site group work =
    let
        ( doc, operations ) =
            Text.insertAfter site (advance (group.size - 1) group.start) group.text work.doc

        state =
            work.state

        new =
            { counter = Text.clock work.doc + 1, site = site }

        from =
            Text.positionOf (Before new) doc
    in
    { doc = doc
    , operations = work.operations ++ operations
    , state = { state | copies = state.copies ++ [ { old = { start = group.start, length = group.size }, new = new } ] }
    , selection =
        case work.selection of
            Just range ->
                Just { range | to = from + group.size }

            Nothing ->
                Just { from = from, to = from + group.size }
    }


{-| Give the text the look it ought to have. Where someone else has changed the
look since, theirs is the newer mark either way and stays. `fresh` are the
copies just made, the only text that someone who may only suggest can style.
-}
patch : By -> List Span -> State -> Text -> ( Text, List Operation )
patch by fresh state doc =
    let
        hidden =
            Set.union state.cancelled state.patches

        { pieces, ending } =
            Copies.draw state.copies
                (Text.blocks doc)
                (List.filter (\mark -> not (Set.member (key mark.id) hidden)) (Text.marks doc))

        comments =
            if by.strictly then
                []

            else
                commentsIn pieces

        commentsIn =
            List.concatMap (.attributes >> Dict.keys)
                >> List.filter Style.isComment
                >> Set.fromList
                >> Set.toList

        ( _, reversed ) =
            List.foldl
                (\piece ( at, done ) ->
                    ( at + piece.size, { position = at, size = piece.size, attributes = piece.attributes } :: done )
                )
                ( 0, [] )
                pieces
    in
    (if by.strictly then
        Style.matchWith (exactly by.site fresh)

     else
        Style.match by.site
    )
        (Style.everyName ++ comments)
        { wanted = List.reverse reversed, ending = Just ending }
        doc


{-| Set an attribute on the characters of `fresh` alone, with marks that end on
them.
-}
exactly : String -> List Span -> { a | from : Int, to : Int, name : String, value : Maybe String } -> Text -> ( Text, List Operation )
exactly site fresh { from, to, name, value } doc =
    List.foldl
        (\{ start, length } ( current, done ) ->
            Text.mark site { from = Before start, to = After (advance (length - 1) start), name = name, value = value } current
                |> Tuple.mapSecond (\more -> done ++ more)
        )
        ( doc, [] )
        (Block.spans from (to - from) (Text.blocks doc) |> List.concatMap (\span -> List.filterMap (overlap span) fresh))


{-| Make the suggestions what they ought to be, as `patch` does for looks.
-}
restate : By -> List Span -> State -> ( Text, List Operation ) -> ( Text, List Operation )
restate by fresh state ( doc, done ) =
    let
        hidden =
            Set.union state.cancelled state.patches

        wanted =
            Claims.readThrough state.copies (List.filter (\mark -> not (Set.member (key mark.id) hidden)) (Text.marks doc))

        ( restated, operations ) =
            Proposed.match by { wanted = wanted, fresh = fresh } doc
    in
    ( restated, done ++ operations )
