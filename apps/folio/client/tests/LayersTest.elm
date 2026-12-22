module LayersTest exposing (suite)

{-| What a place shows when thousands of marks lie over it, and that commands
still see them all.
-}

import Claims
import Decide exposing (Verdict(..))
import Dict exposing (Dict)
import Expect
import Fuzz
import Operation exposing (Edge(..), Mark, isNewer)
import Test exposing (Test, describe, fuzz, test)
import Text exposing (Text)
import Text.Layers as Layers


{-| Marks one inside the other over `x`s.
-}
nested : Int -> (Int -> String) -> Text
nested count name =
    let
        size =
            2 * count + 1

        cover n doc =
            Text.mark "ed"
                { from = Before { counter = n + 1, site = "ed" }
                , to = After { counter = size - n, site = "ed" }
                , name = name n
                , value = Just "1"
                }
                doc
                |> Tuple.first
    in
    List.foldl cover (Tuple.first (Text.edit "ed" (String.repeat size "x") Text.empty)) (List.range 0 (count - 1))


most : Text.Drawing -> Int
most drawing =
    List.map (.attributes >> Dict.size) drawing.pieces |> List.maximum |> Maybe.withDefault 0


{-| The rule, said without any care for speed.
-}
slowly : List Mark -> Dict String String
slowly marks =
    let
        wins mark =
            not (List.any (\other -> other.name == mark.name && isNewer other.id mark.id) marks)

        family mark =
            String.split ":" mark.name |> List.head |> Maybe.withDefault ""

        winners =
            List.filter (\mark -> wins mark && mark.value /= Nothing) marks

        isNear mark =
            List.length (List.filter (\other -> family other == family mark && isNewer other.id mark.id) winners) < Layers.limit
    in
    List.filter isNear winners |> List.filterMap (\mark -> Maybe.map (Tuple.pair mark.name) mark.value) |> Dict.fromList


suite : Test
suite =
    describe "many marks on the same text"
        [ test "a character shows the newest comments only" <|
            \_ ->
                Text.drawing (nested 4000 (\n -> "comment:" ++ String.fromInt n))
                    |> Expect.all [ .pieces >> List.length >> Expect.equal 7999, most >> Expect.equal Layers.limit ]
        , test "and the newest suggestions" <|
            \_ ->
                Claims.annotate (nested 4000 (\n -> "suggest-insert:me-" ++ String.fromInt n))
                    |> Expect.all [ .pieces >> List.length >> Expect.equal 7999, most >> Expect.equal Layers.limit ]
        , test "deciding one that is not shown still decides all of it" <|
            \_ ->
                nested 60 (\n -> "suggest-insert:me-" ++ String.fromInt n)
                    |> Decide.decide "ed" Accepted ((==) "me-0")
                    |> Tuple.first
                    |> (Text.marks >> Claims.read >> .sites >> Dict.values)
                    |> List.concatMap (Debug.toString >> String.indexes "\"suggest-insert:me-0\"")
                    |> Expect.equal []
        , fuzz (Fuzz.list (Fuzz.triple (Fuzz.intRange 0 60) (Fuzz.intRange 0 40) Fuzz.bool)) "opening and closing in any order" <|
            \rolls ->
                let
                    marks =
                        List.indexedMap
                            (\n ( at, name, isSet ) ->
                                { id = { counter = at, site = String.fromInt n }
                                , from = End
                                , to = End
                                , name =
                                    if modBy 5 name == 0 then
                                        "bold"

                                    else
                                        "comment:" ++ String.fromInt name
                                , value =
                                    if isSet then
                                        Just (String.fromInt n)

                                    else
                                        Nothing
                                }
                            )
                            rolls

                    ( gone, kept ) =
                        List.partition (\mark -> modBy 3 mark.id.counter == 0) marks

                    layers =
                        List.foldl Layers.close (List.foldl Layers.open Layers.empty marks) gone
                in
                Layers.shown layers |> Expect.equal (slowly kept)
        ]
