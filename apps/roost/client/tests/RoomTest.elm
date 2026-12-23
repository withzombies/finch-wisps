module RoomTest exposing (suite)

import Expect
import Json.Decode as Decode
import Protocol exposing (FromCall(..), Person, ToPage(..))
import Room
import Test exposing (Test, describe, test)


person : Int -> Bool -> Person
person id camera =
    { id = id, name = "P" ++ String.fromInt id, microphone = True, camera = camera, isHost = False, isSharing = False, hand = Nothing }


room : List ToPage -> Room.Room
room news =
    List.foldl Room.hear Room.empty (Welcome 1 [ person 1 True, person 2 True, person 3 True, person 4 False ] :: news)


small : Room.Room -> List ( Int, Maybe String )
small =
    Room.tiles >> .small >> List.map (\tile -> ( tile.person.id, tile.place ))


large : Room.Room -> Maybe ( Int, Maybe String )
large =
    Room.tiles >> .large >> Maybe.map (\tile -> ( tile.person.id, tile.place ))


suite : Test
suite =
    describe "Room"
        [ test "everybody has one tile, and oneself is last" <|
            \_ -> room [ Large (Just 2), Shows 0 (Just 2), Shows 1 (Just 3) ] |> Expect.all [ large >> Expect.equal (Just ( 2, Just "0" )), small >> Expect.equal [ ( 3, Just "1" ), ( 4, Nothing ), ( 1, Just "me" ) ] ]
        , test "until a place really shows somebody there is only a name" <|
            \_ -> room [ Shows 0 (Just 2), Large (Just 3) ] |> large |> Expect.equal (Just ( 3, Nothing ))
        , test "somebody without a camera can be large" <|
            \_ -> room [ Shows 0 (Just 2), Large (Just 4) ] |> large |> Expect.equal (Just ( 4, Nothing ))
        , test "a screen is shown although the camera is off, but not to its owner" <|
            \_ ->
                let
                    sharing id =
                        Came { id = id, name = "S", microphone = True, camera = False, isHost = False, isSharing = True, hand = Nothing }
                in
                Expect.all
                    [ \_ -> room [ sharing 4, Shows 0 (Just 4), Large (Just 4) ] |> large |> Expect.equal (Just ( 4, Just "0" ))
                    , \_ -> room [ sharing 1 ] |> small |> List.reverse |> List.head |> Expect.equal (Just ( 1, Nothing ))
                    ]
                    ()
        , test "who leaves is gone from everywhere" <|
            \_ -> room [ Large (Just 2), Shows 0 (Just 2), Shows 1 (Just 3), Speaking 2 True, Left 2 ] |> Expect.all [ large >> Expect.equal Nothing, small >> Expect.equal [ ( 3, Just "1" ), ( 4, Nothing ), ( 1, Just "me" ) ], .speaking >> Expect.equal (.speaking (room [])) ]
        , test "words outlive a break, places do not" <|
            \_ -> room [ Shows 0 (Just 2), Said 2 "P2" "hello", Welcome 9 [ person 9 True ] ] |> Expect.all [ .words >> List.map .text >> Expect.equal [ "hello" ], small >> Expect.equal [ ( 9, Just "me" ) ] ]
        , test "the first hand is asked first" <|
            \_ -> room [ Came { id = 2, name = "B", microphone = True, camera = True, isHost = False, isSharing = False, hand = Just 20 }, Came { id = 3, name = "C", microphone = True, camera = True, isHost = False, isSharing = False, hand = Just 10 } ] |> Room.hands |> List.map .name |> Expect.equal [ "C", "B" ]
        , test "reads what the server writes" <|
            \_ ->
                [ """{"message":{"case":"shows","data":{"place":2,"id":null}}}""", """{"message":{"case":"large","data":{"id":3}}}""", """{"message":{"case":"person","data":{"person":{"id":3,"name":"P3","microphone":true,"camera":false,"isHost":false,"isSharing":false,"hand":null}}}}""" ]
                    |> List.map (Decode.decodeString Protocol.fromCall)
                    |> Expect.equal [ Ok (FromServer (Shows 2 Nothing)), Ok (FromServer (Large (Just 3))), Ok (FromServer (Came (person 3 False))) ]
        ]
