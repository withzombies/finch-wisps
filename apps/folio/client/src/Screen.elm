module Screen exposing (Placed, Screen, adopt, at, current, draw, edited, init, load, merge, place, refresh, report, restart)

{-| The document, and what the editor is showing of it. The two can differ,
because the editor draws a moment later than edits arrive.

`shown` holds the document behind the revision the editor last reported and
behind the one it was last given, and never more, so a page left in the
background does not pile them up. While the editor has yet to report the latest
one, newer text waits in `doc` and `behind` is set.

`gone` names the table rows and columns that were removed, which the drawing
does not say.

-}

import Claims
import Dict exposing (Dict)
import Grid
import Operation exposing (Edge, Operation)
import Text exposing (Drawing, Text)


type alias Screen =
    { doc : Text
    , revision : Int
    , reported : Int
    , behind : Bool
    , shown : Dict Int Text
    , drawing : Drawing
    , gone : List String
    }


{-| Where the selection goes. `serial` changes each time, so the editor can tell
a new place from one it has already used.
-}
type alias Placed =
    { serial : Int, anchor : Int, head : Int }


place : ( Edge, Edge ) -> Placed -> Screen -> Placed
place ( anchor, head ) before screen =
    { serial = before.serial + 1, anchor = Text.positionOf anchor screen.doc, head = Text.positionOf head screen.doc }


init : Screen
init =
    { doc = Text.empty
    , revision = 0
    , reported = 0
    , behind = False
    , shown = Dict.singleton 0 Text.empty
    , drawing = Text.drawing Text.empty
    , gone = []
    }


{-| Forget the document but leave the editor as it is until the next one.
-}
restart : Screen -> Screen
restart screen =
    { screen | doc = Text.empty, shown = Dict.empty, behind = False }


{-| The document as of the latest revision given to the editor.
-}
current : Screen -> Text
current screen =
    Maybe.withDefault screen.doc (at screen.revision screen)


at : Int -> Screen -> Maybe Text
at revision screen =
    Dict.get revision screen.shown


{-| Apply other people's edits.
-}
merge : List Operation -> Screen -> Screen
merge operations screen =
    if List.isEmpty operations && not (Dict.isEmpty screen.shown) then
        screen

    else
        refresh (load operations screen)


{-| Take in edits without showing them yet.
-}
load : List Operation -> Screen -> Screen
load operations screen =
    { screen | doc = Text.apply operations screen.doc }


{-| The editor now shows `revision`.
-}
report : Int -> Screen -> Screen
report revision screen =
    let
        next =
            { screen
                | reported = max revision screen.reported
                , shown = Dict.filter (\each _ -> each >= revision) screen.shown
            }
    in
    if next.behind then
        refresh next

    else
        next


{-| Show the latest document, unless the editor has yet to show the one before.
-}
refresh : Screen -> Screen
refresh screen =
    if screen.reported < screen.revision && not (Dict.isEmpty screen.shown) then
        { screen | behind = True }

    else
        draw screen


{-| Show the latest document now, if it looks any different.
-}
draw : Screen -> Screen
draw screen =
    let
        drawing =
            Claims.annotate screen.doc

        gone =
            Grid.removed screen.doc
    in
    if drawing == screen.drawing && gone == screen.gone && not (Dict.isEmpty screen.shown) then
        { screen | behind = False, shown = Dict.insert screen.revision screen.doc screen.shown }

    else
        { screen
            | revision = screen.revision + 1
            , behind = False
            , shown =
                screen.shown
                    |> Dict.filter (\shown _ -> shown == screen.reported)
                    |> Dict.insert (screen.revision + 1) screen.doc
            , drawing = drawing
            , gone = gone
        }


{-| Add our own operations everywhere, so that whichever screen the next edit
is made on already has them.
-}
adopt : List Operation -> Screen -> Screen
adopt operations screen =
    { screen
        | doc = Text.apply operations screen.doc
        , shown = Dict.map (\_ -> Text.apply operations) screen.shown
    }


{-| Add an edit made on the screen `revision`, giving `result`. When nothing
newer is waiting that result is already the document.
-}
edited : Int -> Text -> List Operation -> Screen -> Screen
edited revision result operations screen =
    if revision == screen.revision && not screen.behind then
        { screen | doc = result, reported = revision, shown = Dict.singleton revision result }

    else
        adopt operations { screen | reported = max revision screen.reported }
