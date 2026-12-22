module Rewind exposing (redo, remark, restore, settle, undo)

{-| Going back: undo and redo of our own edits, and restoring a revision. All of
it is new edits, sent like any others. Settling suggestions is here too, since
it can be undone in one step.
-}

import Decide exposing (Verdict)
import Dict
import Operation exposing (Operation)
import Past exposing (Comparison)
import Protocol exposing (ClientMessage)
import Restore
import Screen
import Session exposing (Session, canComment, canEdit, change, commit)
import Suggest.Mark
import Text exposing (Text)
import Undo exposing (Undo)


{-| Return to an earlier version, title included. The change to the text is one
step that can be undone. Like any other new title, the old one stays.
-}
restore : Comparison -> Session -> ( Session, List ClientMessage )
restore version =
    let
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
    undoable
        (\site doc ->
            let
                ( retitled, renaming ) =
                    title site doc

                ( restored, edits ) =
                    Restore.restore site (Past.plain version) retitled
            in
            ( restored, renaming ++ edits )
        )


{-| Accept, reject or withdraw a suggestion, or every one when it has no name.
This works from the text on screen, so nothing is accepted unseen.
-}
settle : Verdict -> Maybe String -> Session -> ( Session, List ClientMessage )
settle verdict name session =
    let
        seen =
            Screen.current session.screen

        chosen each =
            name == Nothing || name == Just each

        decided site doc =
            Decide.decide site verdict chosen seen
                |> Tuple.second
                |> (\operations -> ( Text.apply operations doc, operations ))
    in
    undoable decided session


undoable : (String -> Text -> ( Text, List Operation )) -> Session -> ( Session, List ClientMessage )
undoable make session =
    let
        ( next, messages ) =
            change make session
    in
    ( { next | undo = Undo.record 0 (List.drop (List.length session.unconfirmed) next.unconfirmed) session.undo }, messages )


{-| Add the comments of a file that was just imported. Undoing the import takes
them back.
-}
remark : (String -> Text -> ( Text, List Operation )) -> Session -> ( Session, List ClientMessage )
remark make session =
    let
        ( next, messages ) =
            change make session
    in
    ( { next | undo = Undo.withComments (List.drop (List.length session.unconfirmed) next.unconfirmed) session.undo }, messages )


undo : Session -> ( Session, List ClientMessage )
undo =
    travel Undo.undoAs


redo : Session -> ( Session, List ClientMessage )
redo =
    travel Undo.redoAs


travel : (Undo.By -> Undo -> Text -> Maybe Undo.Reversal) -> Session -> ( Session, List ClientMessage )
travel step session =
    case ( canComment session, session.identity ) of
        ( True, Just identity ) ->
            case step { site = identity.site, strictly = not (canEdit session), mine = Suggest.Mark.mine session } session.undo session.screen.doc of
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
