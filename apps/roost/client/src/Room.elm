module Room exposing (Room, Tile, Words, empty, hands, hear, isHost, tiles)

{-| Who is in the room and who is shown where, from what the server says. No drawing.
-}

import Dict exposing (Dict)
import Protocol exposing (Knock, Person, ToPage(..))
import Set exposing (Set)


type alias Room =
    { me : Int
    , people : Dict Int Person
    , speaking : Set Int

    -- Who is on the large place, whether their camera is on or not.
    , large : Maybe Int

    -- Which place shows whom.
    , places : Dict Int Int
    , words : List Words

    -- Who waits to be let in. Only a host knows.
    , knocks : List Knock
    }


type alias Words =
    { id : Int, name : String, text : String, isMine : Bool }


type alias Tile =
    { person : Person

    -- The place whose picture belongs here, or nothing if only the name can be shown.
    , place : Maybe String
    , isSpeaking : Bool
    , isMe : Bool
    }


empty : Room
empty =
    { me = 0, people = Dict.empty, speaking = Set.empty, large = Nothing, places = Dict.empty, words = [], knocks = [] }


hear : ToPage -> Room -> Room
hear news room =
    case news of
        Welcome me people ->
            -- What was said before a break stays.
            { empty | me = me, people = Dict.fromList (List.map (\p -> ( p.id, p )) people), words = room.words }

        Came person ->
            { room | people = Dict.insert person.id person room.people }

        Left id ->
            { room
                | people = Dict.remove id room.people
                , speaking = Set.remove id room.speaking
                , places = Dict.filter (\_ who -> who /= id) room.places
            }

        Large id ->
            { room | large = id }

        Shows place who ->
            { room | places = Dict.update place (\_ -> who) room.places }

        Speaking id isSpeaking ->
            { room
                | speaking =
                    if isSpeaking then
                        Set.insert id room.speaking

                    else
                        Set.remove id room.speaking
            }

        Said id name text ->
            { room | words = room.words ++ [ { id = id, name = name, text = text, isMine = id == room.me } ] }

        Knocks knocks ->
            { room | knocks = knocks }

        Waiting ->
            room

        Muted ->
            room

        Refused _ ->
            room


{-| The large tile and the small ones: those with a picture first, then the others, and
oneself at the end. Somebody who is large is not small as well.
-}
tiles : Room -> { large : Maybe Tile, small : List Tile }
tiles room =
    let
        -- The first place is the large one, and only the large tile may use it.
        placeOf wanted id =
            Dict.toList room.places
                |> List.filter (\( place, who ) -> who == id && wanted place)
                |> List.head
                |> Maybe.map (Tuple.first >> String.fromInt)

        tile place person =
            { person = person
            , place =
                if person.camera || (person.isSharing && person.id /= room.me) then
                    place

                else
                    Nothing
            , isSpeaking = Set.member person.id room.speaking
            , isMe = person.id == room.me
            }

        large =
            room.large
                |> Maybe.andThen (\id -> Dict.get id room.people)
                |> Maybe.map (\person -> tile (placeOf ((==) 0) person.id) person)

        others =
            Dict.values room.people
                |> List.filter (\person -> person.id /= room.me && Just person.id /= Maybe.map (.person >> .id) large)
                |> List.map (\person -> tile (placeOf ((<) 0) person.id) person)

        ( seen, unseen ) =
            List.partition (\each -> each.place /= Nothing) others

        me =
            Dict.get room.me room.people
                |> Maybe.map (\person -> [ tile (Just "me") person ])
                |> Maybe.withDefault []
    in
    { large = large, small = seen ++ unseen ++ me }


{-| Whose hand is up, the first to raise it first.
-}
hands : Room -> List Person
hands room =
    Dict.values room.people
        |> List.filterMap (\person -> Maybe.map (\when -> ( when, person )) person.hand)
        |> List.sortBy Tuple.first
        |> List.map Tuple.second


isHost : Room -> Bool
isHost room =
    Dict.get room.me room.people |> Maybe.map .isHost |> Maybe.withDefault False
