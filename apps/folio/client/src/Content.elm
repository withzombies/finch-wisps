module Content exposing (Address, Picture, address, encode, isNoteEnd, isWidth, picture)

{-| The values that images and tables keep in attributes. src/model/content\_marks.finch
checks the same things on the server.
-}


type alias Address =
    { table : String, row : String, column : String }


type alias Picture =
    { hash : String, width : Int, height : Int }


{-| Which cell a `cell` attribute names: "table/row/column".
-}
address : String -> Maybe Address
address value =
    case String.split "/" value of
        [ table, row, column ] ->
            if List.all isName [ table, row, column ] then
                Just { table = table, row = row, column = column }

            else
                Nothing

        _ ->
            Nothing


encode : Address -> String
encode { table, row, column } =
    table ++ "/" ++ row ++ "/" ++ column


isName : String -> Bool
isName text =
    text /= "" && String.length text <= 40 && String.all (\char -> Char.isDigit char || Char.isLower char || char == '-') text


{-| An `image` attribute: "hash-widthxheight".
-}
picture : String -> Maybe Picture
picture value =
    case String.split "-" value of
        [ hash, size ] ->
            case List.map (whole 1 12000) (String.split "x" size) of
                [ Just width, Just height ] ->
                    if String.length hash == 64 && String.all (\char -> Char.isDigit char || (char >= 'a' && char <= 'f')) hash then
                        Just { hash = hash, width = width, height = height }

                    else
                        Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


{-| A `note` attribute: "name/open", "name/end" or "name/close".
-}
isNoteEnd : String -> Bool
isNoteEnd value =
    case String.split "/" value of
        [ name, side ] ->
            isName name && List.member side [ "open", "end", "close" ]

        _ ->
            False


isWidth : String -> Bool
isWidth value =
    whole 16 4000 value /= Nothing


whole : Int -> Int -> String -> Maybe Int
whole least most text =
    if text /= "" && String.length text <= 5 && String.all Char.isDigit text then
        String.toInt text
            |> Maybe.andThen
                (\number ->
                    if number >= least && number <= most then
                        Just number

                    else
                        Nothing
                )

    else
        Nothing
