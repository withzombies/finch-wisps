module Restore exposing (Revision, restore)

{-| Go back to an earlier revision by ordinary edits. Only what differs is
changed, so comments and other people's cursors elsewhere stay put. `gone` has
the records about removed rows and columns.

Only accepted text goes back. Suggestions that are open now stay open, wherever
their words are still there, and those that were open then do not return.

-}

import Claims exposing (Kind(..), Shown)
import Dict
import Diff
import Operation exposing (Operation)
import Style exposing (Attributes, Wanted)
import Text exposing (Text)


type alias Revision =
    { runs : List Run, ending : Attributes, gone : List String }


type alias Run =
    { text : String, attributes : Attributes }


restore : String -> Revision -> Text -> ( Text, List Operation )
restore site revision doc =
    let
        target =
            revision.runs
                |> List.filter (.attributes >> isProposal >> not)
                |> List.map (\run -> { size = scalars run.text, text = run.text, attributes = Claims.plain run.attributes })

        accepted =
            List.filter (.proposals >> isProposal >> not) (shown doc)

        ( rewritten, edits ) =
            Diff.splices (String.concat (List.map .text accepted)) (String.concat (List.map .text target))
                |> List.foldr (\change ( current, done ) -> replace site change accepted current |> Tuple.mapSecond (\more -> more :: done)) ( doc, [] )

        ( styled, styling ) =
            Style.match site
                Style.everyName
                { wanted = dress (shown rewritten) target [], ending = Just (Claims.plain revision.ending) }
                rewritten

        flagged =
            List.map .key (Text.entries "table/" styled)

        flag value key ( current, done ) =
            Text.put site key value current |> Tuple.mapSecond (\operations -> done ++ operations)

        cleared =
            List.foldl (flag Nothing) ( styled, [] ) (List.filter (\key -> not (List.member key revision.gone)) flagged)

        ( finished, flags ) =
            List.foldl (flag (Just "yes")) cleared (List.filter (\key -> not (List.member key flagged)) revision.gone)
    in
    ( finished, List.concat (List.reverse edits) ++ styling ++ flags )


shown : Text -> List Shown
shown doc =
    Claims.shown (Claims.read (Text.marks doc)) (Text.drawing doc)


isProposal : Attributes -> Bool
isProposal attributes =
    Dict.keys attributes |> List.any (String.startsWith (Claims.markName Insertion ""))


scalars : String -> Int
scalars =
    String.foldl (\_ total -> total + 1) 0


{-| Replace part of the accepted text. The position does not count proposals,
which stay where they are. Everything after it may have changed already.
-}
replace : String -> Diff.Splice -> List Shown -> Text -> ( Text, List Operation )
replace site { position, removed, inserted } accepted doc =
    let
        -- As if the accepted text were all there is, but with real places.
        count part ( at, found ) =
            ( at + part.size, { part | position = at } :: found )

        alone =
            List.foldl count ( 0, [] ) accepted |> Tuple.second |> List.reverse

        ( shorter, erasing ) =
            Claims.within { from = position, to = position + removed } alone
                |> List.map (\part -> { start = part.start, length = part.size })
                |> (\spans -> Text.erase site spans doc)

        ( longer, inserting ) =
            case Claims.within { from = position - 1, to = position } alone of
                before :: _ ->
                    Text.insertAfter site before.start inserted shorter

                [] ->
                    Text.splice site { position = 0, removed = 0, inserted = inserted } shorter
    in
    ( longer, erasing ++ inserting )


{-| What each stretch should look like: proposals as they do, and the rest as in
the revision.
-}
dress : List Shown -> List { size : Int, text : String, attributes : Attributes } -> List Wanted -> List Wanted
dress parts runs done =
    case ( parts, runs ) of
        ( part :: laterParts, run :: laterRuns ) ->
            if isProposal part.proposals then
                dress laterParts runs ({ position = part.position, size = part.size, attributes = part.attributes } :: done)

            else
                let
                    size =
                        min part.size run.size

                    wanted =
                        { position = part.position, size = size, attributes = run.attributes } :: done

                    restOf =
                        { part | position = part.position + size, size = part.size - size } :: laterParts
                in
                if run.size > size then
                    dress laterParts ({ run | size = run.size - size } :: laterRuns) wanted

                else
                    dress
                        (if part.size > size then
                            restOf

                         else
                            laterParts
                        )
                        laterRuns
                        wanted

        _ ->
            List.reverse done
