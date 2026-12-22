module PastTest exposing (suite)

import Dict
import Expect
import Json.Decode as Decode
import Past exposing (Fate(..))
import Test exposing (Test, describe, test)
import Text


records : List ( String, Maybe String ) -> Text.Text
records =
    List.foldl (\( key, value ) doc -> Text.put "me" key value doc |> Tuple.first) Text.empty


named : Text.Text -> List ( String, Int )
named doc =
    Past.named (Text.records doc) |> List.map (\each -> ( each.name, Maybe.withDefault 0 (Dict.get "ada" each.version) ))


moment : Int -> { version : Dict.Dict String Int, ended : Int }
moment seq =
    { version = Dict.fromList [ ( "ada", seq ) ], ended = seq }


comparison : Past.Comparison
comparison =
    { title = Just "New"
    , formerTitle = Nothing
    , passages =
        [ { text = "kept ", attributes = Dict.empty, fate = Same, by = Nothing }
        , { text = "👩 old", attributes = Dict.empty, fate = Removed, by = Just 1 }
        , { text = "n", attributes = Dict.empty, fate = Added, by = Just 0 }
        , { text = "￼", attributes = Dict.empty, fate = Added, by = Just 0 }
        , { text = "maybe", attributes = Dict.singleton "suggest-insert:a-1" "1", fate = Added, by = Just 1 }
        , { text = "yes", attributes = Dict.empty, fate = Accepted, by = Just 0 }
        ]
    , ending = Dict.empty
    , gone = [ "table/t/gone/r" ]
    , people = [ { id = "1", name = "ada", display = "Ada" }, { id = "2", name = "lin", display = "Lin" }, { id = "3", name = "sam", display = "Sam" } ]
    }


suite : Test
suite =
    describe "Past"
        [ test "each version adds to the one before" <|
            \_ ->
                """[{"seen":{"a":2},"began":1,"ended":2,"people":[]},{"seen":{"b":1},"began":3,"ended":4,"people":[]}]"""
                    |> Decode.decodeString (Past.momentsDecoder (Dict.fromList [ ( "a", 1 ), ( "c", 5 ) ]))
                    |> Result.map (List.map (.version >> Dict.toList))
                    |> Expect.equal (Ok [ [ ( "a", 2 ), ( "c", 5 ) ], [ ( "a", 2 ), ( "b", 1 ), ( "c", 5 ) ] ])
        , test "a named version can be renamed and its name removed" <|
            \_ ->
                let
                    first =
                        Text.empty |> Past.name (moment 1) "First" "me" |> Tuple.first |> Past.name (moment 2) "Second" "me" |> Tuple.first

                    with act doc =
                        Past.named (Text.records doc) |> List.head |> Maybe.map (\each -> act each doc |> Tuple.first) |> Maybe.withDefault doc
                in
                [ first, with (\each -> Past.rename each "Better" "me") first, with (\each -> Past.unname each "me") first ]
                    |> List.map named
                    |> Expect.equal [ [ ( "Second", 2 ), ( "First", 1 ) ], [ ( "Better", 2 ), ( "First", 1 ) ], [ ( "First", 1 ) ] ]
        , test "records that make no sense are left out" <|
            \_ ->
                records [ ( "version/1-x", Just "{" ), ( "version/2-x", Just """{"name":1}""" ), ( "comment/1", Just "hello" ) ]
                    |> named
                    |> Expect.equal []
        , test "restoring leaves out what had been removed" <|
            \_ -> Past.plain comparison |> .runs |> List.map .text |> String.concat |> Expect.equal "kept n￼maybeyes"
        , test "the summary counts characters and skips whoever changed nothing" <|
            \_ ->
                Past.summary comparison
                    |> Expect.equal [ "Renamed from “Untitled” to “New”", "Ada added 1 character and 1 picture, accepted 3 characters", "Lin suggested 5 characters, removed 5 characters" ]
        ]
