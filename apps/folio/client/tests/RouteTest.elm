module RouteTest exposing (suite)

{-| Where signing in may lead. The address it is read from can be written by
anybody, so it must never name another site or lose an invitation.
-}

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "Route"
        [ describe "after signing in" <|
            List.map
                (\( next, expected ) -> test next (\_ -> Route.after (Just next) |> Expect.equal expected))
                [ ( "/d/abc123", "/d/abc123" )
                , ( "/d/a2ab6a1f-c82d-4f71-830a-466fa7ade865", "/d/a2ab6a1f-c82d-4f71-830a-466fa7ade865" )
                , ( "/invite#a2ab6a1f-c82d-4f71.830a-466f.5ec7e7", "/invite#a2ab6a1f-c82d-4f71.830a-466f.5ec7e7" )
                , ( "/account", "/account" )
                , ( "/invite#d.i.5ec7e7", "/invite#d.i.5ec7e7" )
                , ( "https://evil.example/d/abc", "/" )
                , ( "//evil.example", "/" )
                , ( "/\\evil.example", "/" )
                , ( "/d/..%2f..%2fevil", "/" )
                , ( "javascript:alert(1)", "/" )
                , ( "/invite#x\"><script>", "/" )
                ]
        , test "an invitation survives the way through signing in, after the #" <|
            \_ ->
                let
                    address =
                        Route.login (Invite "d.i.5ec7e7")
                in
                Url.fromString ("https://folio.example.com" ++ address)
                    |> Maybe.map Route.fromUrl
                    |> Expect.all
                        [ \_ -> Expect.equal "/login#d.i.5ec7e7" address
                        , Expect.equal (Just (Login (Just "/invite#d.i.5ec7e7")))
                        ]
        ]
