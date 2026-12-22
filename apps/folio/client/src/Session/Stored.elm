module Session.Stored exposing (recalled, stored, unsaved, unsent)

{-| What this browser's own storage means for an editing session. `Device` does the
storing.
-}

import Access exposing (Person, Role)
import Dict exposing (Dict)
import Operation exposing (Operation)
import Protocol exposing (Identity)
import Screen
import Session exposing (Session, Status(..))


{-| Whether leaving now would lose something: an edit that no server has and
that is not stored in this browser either.
-}
unsaved : Session -> Bool
unsaved session =
    List.any (\op -> op.seq > max session.saved session.stored) session.unconfirmed


{-| Whether there is an edit that no server has.
-}
unsent : Session -> Bool
unsent session =
    List.any (\op -> op.seq > session.saved) session.unconfirmed


{-| This browser has stored our edits up to a number.
-}
stored : String -> Int -> Session -> Session
stored site seq session =
    if Maybe.map .site session.identity == Just site then
        { session | stored = max seq session.stored }

    else
        session


{-| Open the browser's own copy, because the server cannot be reached.
-}
recalled : { a | identity : Maybe Identity, role : Role, people : Dict String Person, operations : List Operation } -> Session -> Session
recalled copy session =
    if session.role == Nothing then
        { session
            | status = Offline
            , identity = copy.identity
            , role = Just copy.role
            , people = copy.people
            , screen = Screen.merge copy.operations session.screen
        }

    else
        session
