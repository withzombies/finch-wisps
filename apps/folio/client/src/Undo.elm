module Undo exposing (Reversal, Undo, canRedo, canUndo, empty, record, redo, undo)

{-| Undo that reverses only this person's own changes. A step remembers which
characters and marks it made, never a position or an old copy of the text, so
it still means the same thing after other people have edited around it.

Nothing is ever taken back from a merged document. Reversing a step is itself
an ordinary edit: inserted characters are deleted, deleted ones return as
copies, and new marks give the text the look it would have had without the
marks that were cancelled.

-}

import Copies exposing (Copy, buried, expand, visible)
import Dict
import Look exposing (Range)
import Operation exposing (Change(..), CharId, Edge(..), Operation, Span, advance)
import Set exposing (Set)
import Style
import Text exposing (Text)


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
            case operations of
                [ op ] ->
                    case op.change of
                        Insert id _ text ->
                            if String.contains "\n" text then
                                Other

                            else
                                Typed (advance (scalars text - 1) id)

                        Delete [ _ ] ->
                            Erased

                        _ ->
                            Other

                _ ->
                    Other
    in
    List.foldl add { erase = [], return = [], marks = [], flags = [], last = last, at = at } operations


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
            case ( previous.last, step.last, List.map .change operations ) of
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
undo site (Undo state) doc =
    case state.past of
        step :: earlier ->
            let
                ( back, reversed ) =
                    reverse site step { state | past = earlier, cancelled = Set.union state.cancelled (ids step.marks) } doc
            in
            Just (finish (\next -> { next | future = back :: next.future }) reversed)

        [] ->
            Nothing


redo : String -> Undo -> Text -> Maybe Reversal
redo site (Undo state) doc =
    case state.future of
        step :: later ->
            let
                ( back, reversed ) =
                    reverse site step { state | future = later, cancelled = Set.diff state.cancelled (ids step.marks) } doc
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


reverse : String -> Step -> State -> Text -> ( Step, Work )
reverse site step state doc =
    let
        gone =
            visible (expand state.copies step.erase) (Text.blocks doc)

        ( erased, erasing ) =
            Text.erase site gone doc

        returned =
            List.foldl (return site)
                { doc = erased, operations = erasing, state = state, selection = Nothing }
                (buried step.return (Text.blocks erased))

        ( styled, styling ) =
            if List.isEmpty step.marks && List.isEmpty step.return then
                ( returned.doc, [] )

            else
                patch site returned.state returned.doc

        ( flagged, flagging ) =
            List.foldl (turn site) ( styled, [] ) step.flags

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
look since, theirs is the newer mark either way and stays.
-}
patch : String -> State -> Text -> ( Text, List Operation )
patch site state doc =
    let
        hidden =
            Set.union state.cancelled state.patches

        { pieces, ending } =
            Copies.draw state.copies
                (Text.blocks doc)
                (List.filter (\mark -> not (Set.member (key mark.id) hidden)) (Text.marks doc))

        comments =
            pieces
                |> List.concatMap (.attributes >> Dict.keys)
                |> List.filter Style.isComment
                |> Set.fromList
                |> Set.toList

        ( _, reversed ) =
            List.foldl
                (\piece ( at, done ) ->
                    ( at + piece.size, { position = at, size = piece.size, attributes = piece.attributes } :: done )
                )
                ( 0, [] )
                pieces
    in
    Style.match site (Style.everyName ++ comments) { wanted = List.reverse reversed, ending = Just ending } doc
