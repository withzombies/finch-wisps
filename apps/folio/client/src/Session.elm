module Session exposing (Session, Status(..), canComment, canEdit, change, commit, disconnected, init, opened, perform, positions, quiet, received, selected, signedOut, stop, toolbar)

{-| An editing session, apart from how it is drawn or connected. Each function
returns the messages to send.

The editor can be behind the document. Every event from it names the revision
the person was looking at, and the edit is worked out against that screen and
then merged like anyone else's. An edit that arrived but was not drawn yet is
therefore never mistaken for something the person deleted.

-}

import Access exposing (Person, Role(..))
import Dict exposing (Dict)
import Look exposing (Look, Range)
import Notice
import Operation exposing (Edge(..), Operation)
import Protocol exposing (ClientMessage(..), Identity, ServerMessage(..), Welcome)
import Rich exposing (Action(..))
import Screen exposing (Placed, Screen)
import Tables
import Text exposing (Text)
import Undo exposing (Undo)


type Status
    = Connecting
    | Live
    | Offline
    | Stopped String


{-| `unconfirmed` holds our own edits until every server has them, since the next
server this page connects to may lack what the last one had. `waiting` is set
while some of them build on text that this server has yet to receive.
`placed` is where an edit of ours last put the selection.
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
    , unsaved : Bool
    , waiting : Bool
    , demoted : Bool
    , notice : Maybe String
    }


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
    , unsaved = False
    , waiting = False
    , demoted = False
    , notice = Nothing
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
    may Access.canEdit


canComment : Session -> Bool
canComment =
    may Access.canComment


may : (Role -> Bool) -> Session -> Bool
may allowed session =
    not (hasStopped session) && Maybe.map allowed session.role == Just True && session.identity /= Nothing


hasStopped : Session -> Bool
hasStopped session =
    case session.status of
        Stopped _ ->
            True

        _ ->
            False



-- THE CONNECTION


opened : Session -> ( Session, List ClientMessage )
opened session =
    if hasStopped session then
        ( session, [] )

    else
        ( session, [ Hello session.identity (Text.version session.screen.doc) (Text.voids session.screen.doc) ] )


disconnected : Session -> Session
disconnected session =
    if hasStopped session then
        session

    else
        { session | status = Offline, present = [], cursors = Dict.empty }


{-| The sign-in ended. The text stays, because it may hold unsent work.
-}
signedOut : Session -> Session
signedOut session =
    { session | notice = Just "You are signed out. Sign in again in another tab and this page will reconnect." }


received : ServerMessage -> Session -> ( Session, List ClientMessage )
received message session =
    case message of
        Welcomed welcome ->
            welcomed welcome session

        Edited operations ->
            ( examine (merge operations session), [] )

        Ruled operations notice ->
            ( examine
                { session
                    | screen = Screen.merge operations session.screen
                    , notice = Notice.or session.notice notice
                }
            , []
            )

        Kept seq ->
            ( { session | unconfirmed = List.filter (\op -> op.seq > seq) session.unconfirmed }, [] )

        Waiting True ->
            ( { session | waiting = True, notice = Just Notice.waiting }, [] )

        Waiting False ->
            ( { session
                | waiting = False
                , notice =
                    if session.notice == Just Notice.waiting then
                        Nothing

                    else
                        session.notice
              }
            , []
            )

        Known people ->
            ( { session | people = Dict.union people session.people }, [] )

        Refused reason ->
            if session.demoted && not (String.contains "no longer" reason) then
                -- An edit crossed with the change of access. Start over from
                -- the server's copy, since that edit exists only here. It used
                -- up a number, so start over under another name too.
                ( { init
                    | status = Offline
                    , role = session.role
                    , people = session.people
                    , screen = Screen.restart session.screen
                    , placed = session.placed
                    , notice = Just Notice.demoted
                  }
                , []
                )

            else
                stop reason session

        AccessChanged role ->
            ( { session
                | role = Just role
                , demoted = session.demoted || Maybe.map Access.canEdit session.role == Just True && not (Access.canEdit role)
                , notice = Just (Notice.nowYouCan role)
              }
            , []
            )

        Arrived site person ->
            ( { session
                | people = Dict.insert site person session.people
                , present = site :: List.filter ((/=) site) session.present
              }
            , -- A newcomer does not know where anyone is.
              pointing session.selection
            )

        Departed site ->
            ( { session | present = List.filter ((/=) site) session.present, cursors = Dict.remove site session.cursors }, [] )

        Pointed site anchor head ->
            ( { session | cursors = Dict.insert site ( anchor, head ) session.cursors }, [] )


{-| Take in edits, and say so if some of ours among them have no effect.
-}
merge : List Operation -> Session -> Session
merge operations session =
    let
        isLost op =
            op.void && Maybe.map .site session.identity == Just op.site
    in
    { session
        | screen = Screen.merge operations session.screen
        , notice =
            if List.any isLost operations then
                Just Notice.lost

            else
                session.notice
    }


{-| End editing for good, with the reason. The text stays so it can be copied.
-}
stop : String -> Session -> ( Session, List ClientMessage )
stop reason session =
    ( { session | status = Stopped reason, present = [], cursors = Dict.empty, unsaved = False }, [] )


{-| The person has read the notice.
-}
quiet : Session -> Session
quiet session =
    { session | notice = Nothing }


welcomed : Welcome -> Session -> ( Session, List ClientMessage )
welcomed welcome session =
    let
        seen =
            Maybe.withDefault 0 (Dict.get welcome.identity.site welcome.version)

        unsent =
            List.filter (\op -> op.seq > seen) session.unconfirmed

        current =
            merge welcome.operations session

        joined =
            { current
                | status = Live
                , identity = Just welcome.identity
                , role = Just welcome.role
                , people = Dict.union welcome.people session.people
                , present = welcome.present
                , unconfirmed = List.filter (\op -> op.seq > welcome.kept) session.unconfirmed
                , unsaved = False
                , waiting = False
                , demoted = False
                , notice =
                    if current.notice /= session.notice || session.demoted || Dict.isEmpty session.screen.shown then
                        current.notice

                    else
                        Nothing
            }
    in
    if List.all (Access.permits welcome.role) unsent then
        ( examine joined
        , (if List.isEmpty unsent then
            []

           else
            [ Edit unsent ]
          )
            ++ pointing session.selection
        )

    else
        ( { joined | screen = session.screen, status = Stopped Notice.offlineLost, present = [] }, [] )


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
    case ( canEdit session, session.identity, Screen.at revision session.screen ) of
        ( True, Just identity, Just shown ) ->
            case ( Rich.chosen (toolbar session) action, range.from == range.to ) of
                ( Just ( name, value ), True ) ->
                    ( { session | typing = Dict.insert name value session.typing }, [] )

                _ ->
                    let
                        edit =
                            Tables.perform identity.site session.typing range action shown

                        select { from, to } =
                            ( Text.caretAt from edit.doc, Text.caretAt to edit.doc )

                        next =
                            { session
                                | undo = Undo.record at edit.operations session.undo
                                , typing = Dict.empty
                                , screen = Screen.edited revision edit.doc edit.operations session.screen
                            }
                    in
                    if List.isEmpty edit.operations then
                        ( session, [] )

                    else
                        commit edit.operations
                            (Maybe.map select edit.selection)
                            next

        _ ->
            ( session, [] )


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
            { placed | screen = Screen.draw session.screen, unconfirmed = session.unconfirmed ++ operations, unsaved = session.unsaved || not live }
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
                ( _, operations ) =
                    make identity.site session.screen.doc
            in
            if List.isEmpty operations || not (List.all (\op -> Maybe.map (\role -> Access.permits role op) session.role == Just True) operations) then
                ( session, [] )

            else
                commit operations Nothing { session | screen = Screen.adopt operations session.screen }

        ( _, Nothing ) ->
            ( session, [] )
