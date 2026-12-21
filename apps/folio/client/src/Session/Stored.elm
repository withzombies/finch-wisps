module Session.Stored exposing (kept, recalled, unsaved)

{-| What this browser's own storage means for an editing session. `Device` does the
storing.
-}

import Access exposing (Person, Role)
import Dict exposing (Dict)
import Operation exposing (Operation)
import Protocol exposing (Identity)
import Screen
import Session exposing (Session, Status(..))


{-| Whether leaving now would lose something: an edit that is neither on the
server nor stored in this browser.
-}
unsaved : Session -> Bool
unsaved session =
    List.any (\op -> op.seq > session.kept) session.unconfirmed


{-| This browser has stored our edits up to a number.
-}
kept : String -> Int -> Session -> Session
kept site seq session =
    if Maybe.map .site session.identity == Just site then
        { session | kept = max seq session.kept }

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
