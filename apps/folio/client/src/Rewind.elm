module Rewind exposing (redo, restore, undo)

{-| Going back: undo and redo of our own edits, and restoring a revision. All of
it is new edits, sent like any others.
-}

import Dict
import Protocol exposing (ClientMessage)
import Past exposing (Comparison)
import Restore
import Screen
import Session exposing (Session, canEdit, change, commit)
import Text exposing (Text)
import Undo exposing (Undo)


{-| Return to an earlier version, title included. The change to the text is one
step that can be undone. Like any other new title, the old one stays.
-}
restore : Comparison -> Session -> ( Session, List ClientMessage )
restore version session =
    let
        ( next, messages ) =
            change
                (\site doc ->
                    let
                        ( retitled, renaming ) =
                            title site doc

                        ( restored, edits ) =
                            Restore.restore site (Past.plain version) retitled
                    in
                    ( restored, renaming ++ edits )
                )
                session

        title site doc =
            case ( version.title, Text.entries "title" doc |> List.filter (.key >> (==) "title") ) of
                ( Just wanted, now :: _ ) ->
                    if now.value == wanted then
                        ( doc, [] )

                    else
                        Text.put site "title" (Just wanted) doc

                _ ->
                    -- Never renamed, so it cannot have had another title.
                    ( doc, [] )
    in
    ( { next | undo = Undo.record 0 (List.drop (List.length session.unconfirmed) next.unconfirmed) session.undo }, messages )


undo : Session -> ( Session, List ClientMessage )
undo =
    travel Undo.undo


redo : Session -> ( Session, List ClientMessage )
redo =
    travel Undo.redo


travel : (String -> Undo -> Text -> Maybe Undo.Reversal) -> Session -> ( Session, List ClientMessage )
travel step session =
    case ( canEdit session, session.identity ) of
        ( True, Just identity ) ->
            case step identity.site session.undo session.screen.doc of
                Just back ->
                    let
                        select { from, to } =
                            ( Text.caretAt from back.doc, Text.caretAt to back.doc )

                        next =
                            { session | undo = back.undo, typing = Dict.empty }
                    in
                    if List.isEmpty back.operations then
                        -- Someone else already removed all of it.
                        travel step next

                    else
                        commit back.operations (Maybe.map select back.selection) { next | screen = Screen.adopt back.operations session.screen }

                Nothing ->
                    ( session, [] )

        _ ->
            ( session, [] )
