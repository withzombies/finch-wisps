module Suggest.Restyle exposing (Target(..), breakOf, propose, proposeAs)

{-| Proposing how text should look, without changing how it does.
-}

import Claims exposing (Kind(..), Shown, kindOf, markName, within)
import Dict
import Look
import Operation exposing (Edge(..))
import Rich exposing (Edit)
import Suggest.Mark exposing (Author, markAll, ours)
import Text exposing (Text)


{-| What a change of look is about.
-}
type Target
    = Over Shown
    | Ending


breakOf : Look.Paragraph -> List Shown -> Target
breakOf paragraph parts =
    within { from = paragraph.end, to = paragraph.end + 1 } parts
        |> List.head
        |> Maybe.map Over
        |> Maybe.withDefault Ending


{-| Propose a change of look for each target, adding to what we already propose
there. Asking for the look that is there already takes our proposal back.
-}
propose : Author -> List ( Target, Claims.Change ) -> Text -> Edit
propose =
    proposeIn Nothing


{-| The same as a part of one suggestion.
-}
proposeAs : String -> Author -> List ( Target, Claims.Change ) -> Text -> Edit
proposeAs =
    proposeIn << Just


proposeIn : Maybe String -> Author -> List ( Target, Claims.Change ) -> Text -> Edit
proposeIn given author targets doc =
    let
        board =
            Claims.read (Text.marks doc)

        covered =
            List.filterMap
                (\( target, _ ) ->
                    case target of
                        Over part ->
                            Just part

                        Ending ->
                            Nothing
                )
                targets

        atEnd =
            { proposals = board.ending, attributes = (Text.drawing doc).ending }

        ending =
            if List.length covered < List.length targets then
                Dict.keys board.ending |> List.filterMap kindOf |> List.map Tuple.second |> List.filter author.mine |> List.head

            else
                Nothing

        name =
            case List.filterMap identity [ given, ours author [ Formatting ] covered, ending ] of
                known :: _ ->
                    known

                [] ->
                    ours author [ Insertion ] covered |> Maybe.withDefault (Claims.newName author.site doc)

        mark =
            markName Formatting name

        next place wanted =
            let
                known =
                    Dict.get mark place.proposals |> Maybe.map Claims.changeOf |> Maybe.withDefault Dict.empty

                together =
                    Dict.union wanted known |> Dict.filter (\each value -> Dict.get each place.attributes /= value)
            in
            if together == known then
                Nothing

            else if Dict.isEmpty together then
                Just Nothing

            else
                Just (Just (Claims.encodeChange author.now together))

        ( marked, marking ) =
            targets
                |> List.filterMap
                    (\( target, wanted ) ->
                        case target of
                            Over part ->
                                next { proposals = part.proposals, attributes = part.attributes } wanted
                                    |> Maybe.map (\value -> { first = part.start, size = part.size, value = value })

                            Ending ->
                                Nothing
                    )
                |> markAll author mark doc

        ( done, more ) =
            case
                List.filterMap
                    (\( target, wanted ) ->
                        if target == Ending then
                            next atEnd wanted

                        else
                            Nothing
                    )
                    targets
            of
                value :: _ ->
                    Text.mark author.site { from = End, to = End, name = mark, value = value } marked

                [] ->
                    ( marked, [] )
    in
    { doc = done, operations = marking ++ more, selection = Nothing }
