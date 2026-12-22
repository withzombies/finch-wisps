module Operation exposing (Change(..), CharId, Edge(..), Mark, Operation, Span, Version, advance, isNewer, scalars)

{-| The messages replicas exchange, as in crates/wisp\_crdt/src/operations.finch.
-}

import Dict exposing (Dict)


type alias CharId =
    { counter : Int, site : String }


type alias Span =
    { start : CharId, length : Int }


type Change
    = Insert CharId (Maybe CharId) String
    | Delete (List Span)
    | SetMark Mark
    | Put CharId String (Maybe String)


{-| See `Edge` in operations.finch for which one lets formatting grow.
-}
type Edge
    = Before CharId
    | After CharId
    | End


type alias Mark =
    { id : CharId, from : Edge, to : Edge, name : String, value : Maybe String }


{-| A `void` operation was made by someone who was not allowed to. It is applied
all the same, so that edits built on it still fit, but nothing of it shows.
-}
type alias Operation =
    { site : String, seq : Int, change : Change, void : Bool }


type alias Version =
    Dict String Int


isNewer : CharId -> CharId -> Bool
isNewer a b =
    a.counter > b.counter || (a.counter == b.counter && a.site > b.site)


advance : Int -> CharId -> CharId
advance offset id =
    { id | counter = id.counter + offset }


{-| How many Unicode scalars a text has, which is how positions count.
-}
scalars : String -> Int
scalars =
    String.foldl (\_ total -> total + 1) 0
