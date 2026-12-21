module Operation exposing (Change(..), CharId, Edge(..), Mark, Operation, Span, Version, advance, isNewer)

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


type alias Operation =
    { site : String, seq : Int, change : Change }


type alias Version =
    Dict String Int


isNewer : CharId -> CharId -> Bool
isNewer a b =
    a.counter > b.counter || (a.counter == b.counter && a.site > b.site)


advance : Int -> CharId -> CharId
advance offset id =
    { id | counter = id.counter + offset }
