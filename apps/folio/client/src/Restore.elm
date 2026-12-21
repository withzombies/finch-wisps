module Restore exposing (Revision, restore)

{-| Go back to an earlier revision by ordinary edits. Only what differs is
changed, so comments and other people's cursors elsewhere stay put. `gone` has
the records about removed rows and columns.
-}

import Diff
import Operation exposing (Operation)
import Style exposing (Attributes)
import Text exposing (Text)


type alias Revision =
    { runs : List { text : String, attributes : Attributes }, ending : Attributes, gone : List String }


restore : String -> Revision -> Text -> ( Text, List Operation )
restore site revision doc =
    let
        target =
            String.concat (List.map .text revision.runs)

        replace change ( current, done ) =
            Text.splice site change current
                |> Tuple.mapSecond (\operations -> operations :: done)

        ( rewritten, edits ) =
            List.foldr replace ( doc, [] ) (Diff.splices (Text.toString doc) target)

        ( _, wanted ) =
            List.foldl
                (\run ( at, done ) ->
                    let
                        size =
                            String.foldl (\_ total -> total + 1) 0 run.text
                    in
                    ( at + size, { position = at, size = size, attributes = run.attributes } :: done )
                )
                ( 0, [] )
                revision.runs

        ( styled, styling ) =
            Style.match site
                Style.everyName
                { wanted = List.reverse wanted, ending = Just revision.ending }
                rewritten
        now =
            List.map .key (Text.entries "table/" styled)

        flag value key ( current, done ) =
            Text.put site key value current |> Tuple.mapSecond (\operations -> done ++ operations)

        shown =
            List.foldl (flag Nothing) ( styled, [] ) (List.filter (\key -> not (List.member key revision.gone)) now)

        ( finished, flags ) =
            List.foldl (flag (Just "yes")) shown (List.filter (\key -> not (List.member key now)) revision.gone)
    in
    ( finished, List.concat (List.reverse edits) ++ styling ++ flags )
