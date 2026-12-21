module Link exposing (normalise, safe)

{-| Which addresses may become links. Other people write the document, so an
address is checked when it is entered here and again whenever it is drawn.
-}


{-| The address if it is safe to follow.
-}
safe : String -> Maybe String
safe address =
    let
        lower =
            String.toLower address

        clean =
            String.all (\char -> Char.toCode char > 32 && Char.toCode char /= 127) address
    in
    if clean && List.any (\scheme -> String.startsWith scheme lower && String.length lower > String.length scheme) [ "http://", "https://", "mailto:" ] then
        Just address

    else
        Nothing


{-| Turn what someone typed into a safe address, adding the scheme people
usually leave out.
-}
normalise : String -> Maybe String
normalise typed =
    let
        address =
            String.trim typed

        host =
            address |> String.split "/" |> List.head |> Maybe.withDefault ""
    in
    case safe address of
        Just good ->
            Just good

        Nothing ->
            if String.contains ":" host && not (isPort host) then
                Nothing

            else if String.contains "@" host then
                safe ("mailto:" ++ address)

            else if String.contains "." host || isPort host then
                safe ("https://" ++ address)

            else
                Nothing


isPort : String -> Bool
isPort host =
    case String.split ":" host of
        [ name, number ] ->
            name /= "" && String.toInt number /= Nothing

        _ ->
            False
