module Route exposing (Route(..), after, fromUrl, home, login, toString)

{-| The pages, by address.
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
    | Missing


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Documents Parser.top
        , Parser.map Login (Parser.s "login" <?> Query.string "next")
        , Parser.map Document (Parser.s "d" </> Parser.string)
        ]


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault Missing


toString : Route -> String
toString route =
    case route of
        Login next ->
            Builder.absolute [ "login" ] (List.filterMap (Maybe.map (Builder.string "next")) [ next ])

        Document id ->
            Builder.absolute [ "d", id ] []

        _ ->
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
                Document _ ->
                    Just (toString route)

                _ ->
                    Nothing
            )
        )


{-| Where to go after signing in. `next` comes from the address bar, so anyone
could have written it. It is read as one of our own pages and the address is
built afresh from that, which leaves no way to name another site.
-}
after : Maybe String -> String
after next =
    let
        path =
            Maybe.withDefault home next
    in
    case
        { protocol = Url.Https, host = "", port_ = Nothing, path = path, query = Nothing, fragment = Nothing }
            |> Parser.parse parser
    of
        Just (Document id) ->
            if id /= "" && String.all Char.isAlphaNum id then
                toString (Document id)

            else
                home

        _ ->
            home
