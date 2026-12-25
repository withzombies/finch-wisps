module Connection exposing (begun, disconnected, opened, received, refused, signedOut, stop, unheard)

{-| What an editing session does when the connection comes or goes, and with
everything the server says. Each function returns the messages to send.
-}

import Access exposing (Role(..))
import Dict
import Notice
import Operation exposing (Operation)
import Proposed
import Protocol exposing (ClientMessage(..), ServerMessage(..), Welcome)
import Screen
import Session exposing (Session, Status(..), examine, hasStopped, init, pointing)
import Suggest.Mark
import Text


{-| What the page starts from: this browser's own copy or a history fetched ahead.
Nothing of it is shown before the server has said that this person may see it.
-}
begun : List Operation -> Session -> Session
begun operations session =
    if session.status == Live || hasStopped session then
        session

    else
        { session | screen = Screen.load operations session.screen }


{-| The socket is open, so say what this page has.
-}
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
        { session | status = Offline, present = [], cursors = Dict.empty, early = [] }


{-| The sign-in ended. The text stays, because it may hold unsent work.
-}
signedOut : Session -> Session
signedOut session =
    { session | notice = Just "You are signed out. Sign in again in another tab and this page will reconnect." }


{-| The server may hear of the document later, or the next one knows it.
-}
unheard : Session -> Session
unheard session =
    { session | notice = Just Notice.unheard }


received : ServerMessage -> Session -> ( Session, List ClientMessage )
received message session =
    case message of
        Welcomed welcome ->
            welcomed welcome session

        Edited operations ->
            if session.status == Live then
                ( examine (merge operations session), [] )

            else
                -- A long history comes in parts. Laying the document out again for
                -- each of them takes time with the square of their number.
                ( { session | early = operations :: session.early }, [] )

        Ruled operations notice ->
            ( examine
                { session
                    | screen =
                        if session.status == Live then
                            Screen.merge operations session.screen

                        else
                            -- In the order in which they came.
                            session.screen |> Screen.load (parts session) |> Screen.load operations
                    , early = []
                    , notice = Notice.or session.notice notice
                }
            , []
            )

        Saved seq ->
            ( { session | saved = max seq session.saved }, [] )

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
    noting operations { session | screen = Screen.merge operations session.screen }


{-| What came ahead of the welcome, from the first on.
-}
parts : Session -> List Operation
parts session =
    List.concat (List.reverse session.early)


{-| Take in everything up to the welcome, and show it.
-}
arrive : List Operation -> Session -> Session
arrive operations session =
    noting operations { session | screen = Screen.refresh (Screen.load operations session.screen) }


noting : List Operation -> Session -> Session
noting operations session =
    let
        isLost op =
            op.void && Maybe.map .site session.identity == Just op.site
    in
    { session
        | notice =
            if List.any isLost operations then
                Just Notice.lost

            else
                session.notice
    }


{-| The server ended the conversation and says that coming back would not help. That is
so, except for one case. After a conflict (4409), an edit crossed with a change of
access, or with an editor accepting the suggestion it was about. Start over from the
server's copy, since that edit exists only here. It used up a number, so start over
under another name too.
-}
refused : Int -> String -> Session -> ( Session, List ClientMessage )
refused code reason session =
    if code == 4409 && (session.demoted || session.role == Just Commenter) then
        ( { init
            | status = Offline
            , role = session.role
            , people = session.people
            , screen = Screen.restart session.screen
            , placed = session.placed
            , suggesting = session.suggesting
            , now = session.now
            , notice =
                Just
                    (if session.demoted then
                        Notice.demoted

                     else
                        Notice.settled
                    )
          }
        , []
        )

    else
        stop reason session


{-| End editing for good, with the reason. The text stays so it can be copied.
-}
stop : String -> Session -> ( Session, List ClientMessage )
stop reason session =
    ( { session | status = Stopped reason, present = [], cursors = Dict.empty }, [] )


welcomed : Welcome -> Session -> ( Session, List ClientMessage )
welcomed welcome before =
    let
        session =
            if before.notice == Just Notice.unheard then
                { before | notice = Nothing }

            else
                before

        seen =
            Maybe.withDefault 0 (Dict.get welcome.identity.site welcome.version)

        unsent =
            List.filter (\op -> op.seq > seen) session.unconfirmed

        current =
            arrive (parts session ++ welcome.operations) session

        joined =
            { current
                | status = Live
                , identity = Just welcome.identity
                , role = Just welcome.role
                , people = Dict.union welcome.people session.people
                , present = welcome.present
                , unconfirmed = List.filter (\op -> op.seq > welcome.kept) session.unconfirmed
                , saved = seen
                , waiting = False
                , early = []
                , demoted = False
                , notice =
                    if current.notice /= session.notice || session.demoted || Dict.isEmpty session.screen.shown then
                        current.notice

                    else
                        Nothing
            }
    in
    if Proposed.lawful welcome.role (Suggest.Mark.mine joined) joined.screen.doc unsent then
        ( examine joined
        , (if List.isEmpty unsent then
            []

           else
            [ Edit unsent ]
          )
            ++ pointing session.selection
        )

    else
        ( { joined
            | screen = session.screen
            , present = []
            , status =
                Stopped
                    (if session.role == Just welcome.role then
                        Notice.offlineSettled

                     else
                        Notice.offlineLost
                    )
          }
        , []
        )
