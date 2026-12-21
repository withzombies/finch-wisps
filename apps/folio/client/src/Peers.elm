module Peers exposing (Peer, colour, initials, me, others, peers, personAt)

{-| Who else is here, and where.
-}

import Access exposing (Person)
import Dict
import Screen
import Session exposing (Session)
import Text


type alias Peer =
    { site : String, person : Person, anchor : Int, head : Int }


me : Session -> Maybe Person
me session =
    session.identity |> Maybe.andThen (\identity -> Dict.get identity.site session.people)


personAt : Session -> String -> Person
personAt session site =
    Dict.get site session.people |> Maybe.withDefault Access.unknownPerson


{-| Where everyone else is, in the text on screen.
-}
peers : Session -> List Peer
peers session =
    let
        shown =
            Screen.current session.screen
    in
    session.present
        |> List.filterMap
            (\site ->
                Dict.get site session.cursors
                    |> Maybe.map
                        (\( anchor, head ) ->
                            { site = site
                            , person = personAt session site
                            , anchor = Text.positionOf anchor shown
                            , head = Text.positionOf head shown
                            }
                        )
            )


{-| Everyone else with the document open, each once however many tabs they have.
-}
others : Session -> List Person
others session =
    let
        mine =
            me session |> Maybe.map .id |> Maybe.withDefault ""
    in
    session.present
        |> List.map (personAt session)
        |> List.filter (\person -> person.id /= mine)
        |> List.map (\person -> ( person.id, person ))
        |> Dict.fromList
        |> Dict.values


{-| One of eight colours, the same for a person everywhere and always.
-}
colour : Person -> Int
colour person =
    String.foldl (\char sum -> modBy 65521 (sum * 31 + Char.toCode char)) 7 person.id |> modBy 8


initials : Person -> String
initials person =
    String.words person.display
        |> List.map (String.left 1)
        |> List.take 2
        |> String.concat
        |> String.toUpper
