module Route exposing (Route(..), after, fromUrl, home, login, toString)

{-| The pages, by address. Links from letters carry their token after a `#`, the
part of an address that a browser never sends to a server.
-}

import Url exposing (Url)
import Url.Builder as Builder
import Url.Parser as Parser exposing ((</>), (<?>), Parser)
import Url.Parser.Query as Query


{-| `Login` holds the page to go to afterwards.
-}
type Route
    = Login (Maybe String)
    | Documents
    | Document String
    | Account
    | Forgot
    | Reset String
    | Confirm String
    | Invite String
    | Missing


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Documents Parser.top
        , Parser.map toLogin (Parser.s "login" <?> Query.string "next" </> Parser.fragment identity)
        , Parser.map Document (Parser.s "d" </> Parser.string)
        , Parser.map Account (Parser.s "account")
        , Parser.map Forgot (Parser.s "forgot")
        , Parser.map Reset (Parser.s "reset" </> token)
        , Parser.map Confirm (Parser.s "confirm" </> token)
        , Parser.map Invite (Parser.s "invite" </> token)
        ]


token : Parser (String -> a) a
token =
    Parser.fragment (Maybe.withDefault "")


{-| Someone with an invitation keeps its token after the `#` while signing in.
-}
toLogin : Maybe String -> Maybe String -> Route
toLogin next invitation =
    case invitation of
        Just found ->
            Login (Just (invite ++ found))

        Nothing ->
            Login next


invite : String
invite =
    "/invite#"


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault Missing


toString : Route -> String
toString route =
    case route of
        Login next ->
            case Maybe.map (\page -> ( String.startsWith invite page, page )) next of
                Just ( True, page ) ->
                    "/login#" ++ String.dropLeft (String.length invite) page

                _ ->
                    Builder.absolute [ "login" ] (List.filterMap (Maybe.map (Builder.string "next")) [ next ])

        Document id ->
            Builder.absolute [ "d", id ] []

        Account ->
            "/account"

        Forgot ->
            "/forgot"

        Reset found ->
            "/reset#" ++ found

        Confirm found ->
            "/confirm#" ++ found

        Invite found ->
            invite ++ found

        Documents ->
            home

        Missing ->
            home


home : String
home =
    "/"


{-| Sign in, then come back to `route`.
-}
login : Route -> String
login route =
    toString
        (Login
            (case route of
                Documents ->
                    Nothing

                _ ->
                    Just (toString route)
            )
        )


{-| Where to go after signing in. `next` comes from the address bar, so anyone
could have written it. It is read as one of our own pages and the address is
built afresh from that, which leaves no way to name another site.
-}
after : Maybe String -> String
after next =
    let
        ( path, fragment ) =
            case String.split "#" (Maybe.withDefault home next) of
                before :: rest ->
                    ( before, List.head rest )

                [] ->
                    ( home, Nothing )
    in
    case
        { protocol = Url.Https, host = "", port_ = Nothing, path = path, query = Nothing, fragment = fragment }
            |> Parser.parse parser
    of
        Just (Document id) ->
            if id /= "" && String.all isPlain id then
                toString (Document id)

            else
                home

        Just (Invite found) ->
            if String.all (\char -> isPlain char || char == '.') found then
                toString (Invite found)

            else
                home

        Just Account ->
            toString Account

        _ ->
            home


{-| What ids are made of. New ones are UUIDs, and older ones have no hyphens.
-}
isPlain : Char -> Bool
isPlain char =
    Char.isAlphaNum char || char == '-'
