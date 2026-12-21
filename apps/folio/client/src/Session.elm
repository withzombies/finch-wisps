module Session exposing (Session, Status(..), canComment, canEdit, change, commit, disconnected, init, opened, perform, positions, quiet, received, selected, signedOut, stop, suggests, toolbar)

{-| An editing session, apart from how it is drawn or connected. Each function
returns the messages to send.

The editor can be behind the document. Every event from it names the revision
the person was looking at, and the edit is worked out against that screen and
then merged like anyone else's. An edit that arrived but was not drawn yet is
therefore never mistaken for something the person deleted.

-}

import Access exposing (Person, Role(..), ability)
import Dict exposing (Dict)
import Look exposing (Look, Range)
import Operation exposing (Edge(..), Operation)
import Protocol exposing (ClientMessage(..), Identity, ServerMessage(..), Welcome)
import Proposed
import Rich exposing (Action(..))
import Screen exposing (Screen)
import Style
import Suggest
import Text exposing (Text)
import Undo exposing (Undo)


type Status
    = Connecting
    | Live
    | Offline
    | Stopped String


{-| `unconfirmed` holds our own edits until the server reports them.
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
    , unsaved : Bool
    , demoted : Bool
    , notice : Maybe String
    , suggesting : Bool
    , now : Int
    }


{-| `serial` changes each time, so the editor can tell a new place from one it
has already used.
-}
type alias Placed =
    { serial : Int, anchor : Int, head : Int }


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
    , look = { inline = Dict.empty, paragraph = Dict.empty }
    , undo = Undo.empty
    , unconfirmed = []
    , unsaved = False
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
canEdit session =
    case ( session.status, session.role ) of
        ( Stopped _, _ ) ->
            False

        ( _, Just role ) ->
            Access.canEdit role && session.identity /= Nothing

        ( _, Nothing ) ->
            False


canComment : Session -> Bool
canComment session =
    case ( session.status, session.role ) of
        ( Stopped _, _ ) ->
            False

        ( _, role ) ->
            Maybe.map Access.canComment role == Just True && session.identity /= Nothing


{-| Whether what is typed becomes a suggestion. To someone who may only comment
there is nothing else it could become.
-}
suggests : Session -> Bool
suggests session =
    canComment session && (session.suggesting || not (canEdit session))




-- THE CONNECTION


opened : Session -> ( Session, List ClientMessage )
opened session =
    case session.status of
        Stopped _ ->
            ( session, [] )

        _ ->
            ( session, [ Hello session.identity (Text.version session.screen.doc) ] )


disconnected : Session -> Session
disconnected session =
    case session.status of
        Stopped _ ->
            session

        _ ->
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
            ( examine { session | screen = Screen.merge operations session.screen }, [] )

        Refused reason ->
            if (session.demoted || session.role == Just Commenter) && not (String.contains "no longer" reason) then
                -- An edit crossed with the change of access, or with an editor
                -- accepting the suggestion it was about. Start over from the
                -- server's copy, since that edit exists only here.
                ( { init
                    | status = Offline
                    , identity = session.identity
                    , role = session.role
                    , people = session.people
                    , screen = Screen.restart session.screen
                    , placed = session.placed
                    , now = session.now
                    , notice =
                        Just
                            (if session.demoted then
                                "Your access changed, so your last edit was not saved."

                             else
                                "That text had just been accepted or changed, so your last edit was not saved."
                            )
                  }
                , []
                )

            else
                stop reason session

        AccessChanged role ->
            ( { session
                | role = Just role
                , demoted = session.demoted || Maybe.map Access.canEdit session.role == Just True && not (Access.canEdit role)
                , notice = Just ("You can now " ++ ability role ++ ".")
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

        joined =
            { session
                | status = Live
                , identity = Just welcome.identity
                , role = Just welcome.role
                , people = Dict.union welcome.people session.people
                , present = welcome.present
                , unconfirmed = unsent
                , unsaved = False
                , demoted = False
                , notice =
                    if session.demoted || Dict.isEmpty session.screen.shown then
                        session.notice

                    else
                        Nothing
            }

        merged =
            Screen.merge welcome.operations session.screen
    in
    if Proposed.lawful welcome.role (Suggest.mine joined) merged.doc unsent then
        ( examine { joined | screen = merged }
        , (if List.isEmpty unsent then
            []

           else
            [ Edit unsent ]
          )
            ++ pointing session.selection
        )

    else
        ( { joined
            | status =
                Stopped
                    (if session.role == Just welcome.role then
                        "a suggestion you changed offline had been accepted, so your latest edits could not be saved"

                     else
                        "your access changed while you were offline, so your latest edits could not be saved"
                    )
            , present = []
          }
        , []
        )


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
    let
        choose name value =
            Dict.update name (always value)
    in
    { inline = Dict.foldl choose session.look.inline session.typing, paragraph = session.look.paragraph }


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
            case ( Rich.chosen action (toolbar session), range.from == range.to ) of
                ( Just ( name, value ), True ) ->
                    ( { session | typing = Dict.insert name value session.typing }, [] )

                _ ->
                    let
                        edit =
                            if suggests session then
                                Suggest.perform { site = identity.site, mine = Suggest.mine session, now = session.now } session.typing range action shown

                            else
                                Rich.perform identity.site session.typing range action shown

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
                        ( { session | notice = if suggests session && range.to - range.from > Suggest.limit then Just Suggest.tooMuch else session.notice }, [] )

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
                Just (( anchor, head ) as new) ->
                    { session
                        | selection = Just new
                        , placed =
                            { serial = session.placed.serial + 1
                            , anchor = Text.positionOf anchor session.screen.doc
                            , head = Text.positionOf head session.screen.doc
                            }
                    }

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
                ( doc, operations ) =
                    make identity.site session.screen.doc
            in
            if List.isEmpty operations || not (Maybe.map (\role -> Proposed.lawful role (Suggest.mine session) doc operations) session.role == Just True) then
                ( session, [] )

            else
                commit operations Nothing { session | screen = Screen.adopt operations session.screen }

        ( _, Nothing ) ->
            ( session, [] )
