module Session exposing (Session, Status(..), canComment, canEdit, change, commit, examine, hasStopped, init, perform, pointing, positions, quiet, selected, suggests, toolbar)

{-| An editing session, apart from how it is drawn. Each function returns the
messages to send. What the server says is up to Connection.

The editor can be behind the document. Every event from it names the revision
the person was looking at, and the edit is worked out against that screen and
then merged like anyone else's. An edit that arrived but was not drawn yet is
therefore never mistaken for something the person deleted.

-}

import Access exposing (Person, Role(..), ability)
import Dict exposing (Dict)
import Look exposing (Look, Range)
import Notes
import Operation exposing (Edge(..), Operation)
import Proposed
import Protocol exposing (ClientMessage(..), Identity)
import Rich exposing (Action(..))
import Screen exposing (Placed, Screen)
import Suggest
import Suggest.Mark
import Tables
import Text exposing (Text)
import Undo exposing (Undo)


type Status
    = Connecting
    | Live
    | Offline
    | Stopped String


{-| `unconfirmed` holds our own edits until every server has them, since the next
server this page connects to may lack what the last one had. `saved` is the
number of the latest that some server has, and `stored` of the latest that this
browser has stored. `waiting` is set while some of them build on text that this
server has yet to receive.
`early` holds the parts of a long history that came ahead of the welcome, the last
of them first.
`placed` is where an edit of ours last put the selection. `suggesting` is what
an editor chose, and `now` is the time for dating suggestions.
-}
type alias Session =
    { status : Status
    , identity : Maybe Identity
    , role : Maybe Role
    , people : Dict String Person
    , present : List String
    , cursors : Dict String ( Edge, Edge )
    , screen : Screen
    , selection : Maybe ( Edge, Edge )
    , placed : Placed
    , typing : Dict String (Maybe String)
    , look : Look
    , undo : Undo
    , unconfirmed : List Operation
    , saved : Int
    , stored : Int
    , waiting : Bool
    , early : List (List Operation)
    , demoted : Bool
    , notice : Maybe String
    , suggesting : Bool
    , now : Int
    }


{-| Before the server has answered.
-}
init : Session
init =
    { status = Connecting
    , identity = Nothing
    , role = Nothing
    , people = Dict.empty
    , present = []
    , cursors = Dict.empty
    , screen = Screen.init
    , selection = Nothing
    , placed = { serial = 0, anchor = 0, head = 0 }
    , typing = Dict.empty
    , look = { inline = Dict.empty, paragraph = Dict.empty, table = Nothing }
    , undo = Undo.empty
    , unconfirmed = []
    , saved = 0
    , stored = 0
    , waiting = False
    , early = []
    , demoted = False
    , notice = Nothing
    , suggesting = False
    , now = 0
    }


{-| Where our selection is, in the text on screen.
-}
positions : Session -> Maybe { anchor : Int, head : Int }
positions session =
    Maybe.map
        (\( anchor, head ) -> { anchor = Text.positionOf anchor (Screen.current session.screen), head = Text.positionOf head (Screen.current session.screen) })
        session.selection


rangeOf : { anchor : Int, head : Int } -> Range
rangeOf { anchor, head } =
    { from = min anchor head, to = max anchor head }


canEdit : Session -> Bool
canEdit =
    isAllowed Access.canEdit


canComment : Session -> Bool
canComment =
    isAllowed Access.canComment


isAllowed : (Role -> Bool) -> Session -> Bool
isAllowed can session =
    not (hasStopped session) && Maybe.map can session.role == Just True && session.identity /= Nothing


hasStopped : Session -> Bool
hasStopped session =
    case session.status of
        Stopped _ ->
            True

        _ ->
            False


{-| Whether what is typed becomes a suggestion, as it always does for commenters.
-}
suggests : Session -> Bool
suggests session =
    canComment session && (session.suggesting || not (canEdit session))


{-| The person has read the notice.
-}
quiet : Session -> Session
quiet session =
    { session | notice = Nothing }


{-| Say where our selection is, if it is anywhere.
-}
pointing : Maybe ( Edge, Edge ) -> List ClientMessage
pointing selection =
    case selection of
        Just ( anchor, head ) ->
            [ Point anchor head ]

        Nothing ->
            []



-- THE SELECTION


{-| Work out what the toolbar should show.
-}
examine : Session -> Session
examine session =
    case positions session of
        Just place ->
            { session | look = Look.look (rangeOf place) session.screen.drawing }

        Nothing ->
            session


{-| The look of the selection, with formatting chosen for the next characters.
-}
toolbar : Session -> Look
toolbar session =
    Look.with session.typing session.look


{-| The editor shows `revision`, with this selected.
-}
selected : Int -> Maybe { anchor : Int, head : Int } -> Session -> ( Session, List ClientMessage )
selected revision place session =
    case Screen.at revision session.screen of
        Nothing ->
            ( session, [] )

        Just shown ->
            let
                selection =
                    case place of
                        Just { anchor, head } ->
                            Just ( Text.caretAt anchor shown, Text.caretAt head shown )

                        Nothing ->
                            session.selection

                moved =
                    selection /= session.selection

                screen =
                    Screen.report revision session.screen

                next =
                    { session | selection = selection, screen = screen }
            in
            ( if moved then
                examine { next | typing = Dict.empty }

              else if screen.revision /= session.screen.revision then
                examine next

              else
                next
            , if moved && session.status == Live then
                pointing selection

              else
                []
            )



-- EDITING


{-| Carry out an action on the text the person saw. Without a revision and a
range it applies to the last known selection, as a toolbar button does.
-}
perform : Float -> Maybe ( Int, Range ) -> Action -> Session -> ( Session, List ClientMessage )
perform at place action session =
    let
        ( revision, range ) =
            case ( place, positions session ) of
                ( Just given, _ ) ->
                    given

                ( Nothing, Just here ) ->
                    ( session.screen.revision, rangeOf here )

                ( Nothing, Nothing ) ->
                    ( session.screen.revision, { from = session.screen.drawing.size, to = session.screen.drawing.size } )
    in
    case ( canComment session, session.identity, Screen.at revision session.screen ) of
        ( True, Just identity, Just shown ) ->
            carryOut at revision (Notes.prepare identity.site range action shown) identity shown session

        _ ->
            ( session, [] )


carryOut : Float -> Int -> { range : Range, action : Action, back : Int } -> Identity -> Text -> Session -> ( Session, List ClientMessage )
carryOut at revision { range, action, back } identity shown session =
    case ( Rich.chosen (toolbar session) action, range.from == range.to ) of
        ( Just ( name, value ), True ) ->
            ( { session | typing = Dict.insert name value session.typing }, [] )

        _ ->
            let
                edit =
                    if suggests session then
                        Suggest.perform { site = identity.site, mine = Suggest.Mark.mine session, now = session.now } session.typing range action shown

                    else
                        Tables.perform identity.site session.typing range action shown

                select { from, to } =
                    ( Text.caretAt (from - back) edit.doc, Text.caretAt (to - back) edit.doc )

                next =
                    { session
                        | undo = Undo.record at edit.operations session.undo
                        , typing = Dict.empty
                        , screen = Screen.edited revision edit.doc edit.operations session.screen
                    }
            in
            if List.isEmpty edit.operations then
                ( case ( suggests session, Suggest.refusal range action shown ) of
                    ( True, Just reason ) ->
                        { session | notice = Just reason }

                    _ ->
                        session
                , []
                )

            else
                commit edit.operations
                    (Maybe.map select edit.selection)
                    next


{-| Draw our own edit at once and send it. The document already has it.
-}
commit : List Operation -> Maybe ( Edge, Edge ) -> Session -> ( Session, List ClientMessage )
commit operations selection session =
    let
        live =
            session.status == Live

        placed =
            case selection of
                Just new ->
                    { session | selection = Just new, placed = Screen.place new session.placed session.screen }

                Nothing ->
                    session

        next =
            { placed | screen = Screen.draw session.screen, unconfirmed = session.unconfirmed ++ operations }
    in
    ( examine next
    , if live then
        Edit operations
            :: (if selection == Nothing || selection == session.selection then
                    []

                else
                    pointing selection
               )

      else
        []
    )


{-| Make a change that does not depend on what was on screen, such as a new
title or a comment. It is not part of undo.
-}
change : (String -> Text -> ( Text, List Operation )) -> Session -> ( Session, List ClientMessage )
change make session =
    case ( session.status, session.identity ) of
        ( Stopped _, _ ) ->
            ( session, [] )

        ( _, Just identity ) ->
            let
                ( doc, operations ) =
                    make identity.site session.screen.doc
            in
            if List.isEmpty operations || not (Maybe.map (\role -> Proposed.lawful role (Suggest.Mark.mine session) doc operations) session.role == Just True) then
                ( session, [] )

            else
                commit operations Nothing { session | screen = Screen.adopt operations session.screen }

        ( _, Nothing ) ->
            ( session, [] )
