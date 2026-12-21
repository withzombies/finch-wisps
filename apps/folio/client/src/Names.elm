module Names exposing (Names, between, make, spread)

{-| New names for tables, rows and columns. No two edits ever make the same one,
and the names of columns sort in the order of the columns.
-}

import Text exposing (Text)


{-| What makes the names of one edit unlike any others.
-}
type alias Names =
    { table : Int -> String, row : Int -> String, tail : Int -> String }


make : String -> Text -> Names
make site doc =
    let
        stem =
            String.left 8 site ++ base36 (Text.clock doc)

        name kind index =
            kind ++ stem ++ "-" ++ base36 index
    in
    { table = name "t", row = name "r", tail = name "" }


digits : List Char
digits =
    String.toList "-0123456789abcdefghijklmnopqrstuvwxyz"


digitAt : Int -> Char
digitAt index =
    List.drop index digits |> List.head |> Maybe.withDefault 'z'


valueOf : Char -> Int
valueOf char =
    List.indexedMap Tuple.pair digits
        |> List.filter (Tuple.second >> (==) char)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0


base36 : Int -> String
base36 number =
    if number < 36 then
        String.fromChar (digitAt (number + 1))

    else
        base36 (number // 36) ++ String.fromChar (digitAt (modBy 36 number + 1))


{-| `count` column names from left to right, with room between them.
-}
spread : Names -> Int -> List String
spread { tail } count =
    List.range 1 count
        |> List.map
            (\index ->
                let
                    place =
                        index * 37 * 37 // (count + 1)
                in
                String.fromList [ digitAt (place // 37), digitAt (max 1 (modBy 37 place)) ] ++ "-" ++ tail index
            )


{-| A name that sorts between two others. Names are read as fractions, with the
dash as zero, so there is always one. Without a second name, any after the
first will do.
-}
between : String -> String -> Maybe String -> Maybe String
between tail low high =
    let
        go one two =
            let
                a =
                    List.head one |> Maybe.map valueOf |> Maybe.withDefault 0

                b =
                    case two of
                        Just list ->
                            List.head list |> Maybe.map valueOf |> Maybe.withDefault 0

                        Nothing ->
                            37

                rest =
                    List.drop 1 one
            in
            if b - a > 1 then
                [ digitAt ((a + b) // 2) ]

            else if a < b then
                digitAt a :: go rest Nothing

            else if List.isEmpty one && Maybe.map List.isEmpty two /= Just False then
                []

            else
                digitAt a :: go rest (Maybe.map (List.drop 1) two)

        found =
            String.fromList (go (String.toList low) (Maybe.map String.toList high)) ++ "-" ++ tail
    in
    if String.length found <= 40 && low < found && Maybe.withDefault True (Maybe.map (\each -> found < each) high) then
        Just found

    else
        Nothing
