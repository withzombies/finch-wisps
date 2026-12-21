module SessionTest exposing (suite)

import Dict
import Expect
import Protocol exposing (ClientMessage(..), ServerMessage(..))
import Session exposing (Session, Status(..))
import Test exposing (Test, describe, test)
import Text exposing (Operation)


other : String -> String -> ( Text.Text, List Operation )
other target start =
    Text.edit "other" target (Text.empty |> Text.edit "seed" start |> Tuple.first)


begin : String -> Session
begin start =
    let
        ( _, operations ) =
            Text.edit "seed" start Text.empty
    in
    Session.received (Welcome { site = "me", key = "k" } (Dict.fromList [ ( "seed", 1 ) ]) operations) Session.init
        |> Tuple.first


suite : Test
suite =
    describe "Session"
        [ test "a remote edit not yet drawn survives the next keystroke" <|
            \_ ->
                let
                    shown =
                        begin "cat"

                    behind =
                        (Session.content shown).revision

                    merged =
                        Session.received (Edited (Tuple.second (other "cat dog" "cat"))) shown
                            |> Tuple.first
                            |> Session.typed behind "a cat"
                            |> Tuple.first
                            |> Session.typed behind "a big cat"
                            |> Tuple.first
                in
                Expect.equal "a big cat dog" (Session.content merged).text
        , test "typing alone does not redraw the text box" <|
            \_ ->
                let
                    before =
                        begin "cat"

                    after =
                        Session.typed (Session.content before).revision "cats" before |> Tuple.first
                in
                Expect.equal (Session.content before).revision (Session.content after).revision
        , test "offline edits are sent once after reconnecting" <|
            \_ ->
                let
                    start =
                        begin "cat"

                    ( offline, quiet ) =
                        Session.disconnected start |> Session.typed (Session.content start).revision "cats"

                    ( _, resent ) =
                        Session.received (Welcome { site = "me", key = "k" } (Dict.fromList [ ( "seed", 1 ) ]) []) offline

                    ( _, already ) =
                        Session.received (Welcome { site = "me", key = "k" } (Dict.fromList [ ( "seed", 1 ), ( "me", 1 ) ]) []) offline
                in
                Expect.equal ( [], [ Edit offline.unconfirmed ], [] ) ( quiet, resent, already )
        ]
