module ApiTest exposing (suite)

import Api
import Expect
import Field
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.refusal"
        [ test "a form gets each message with its field" <|
            \_ ->
                Api.refusal 422 twoFields
                    |> Expect.equal
                        { status = 422
                        , reason = "Name is taken. Password must have at least 10 characters."
                        , fields = [ ( "name", "is taken" ), ( "password", "must have at least 10 characters" ) ]
                        }
        , test "a reason of its own is shown as it is" <|
            \_ ->
                Api.refusal 403 """{"error":{"status":403,"reason":"that is not your current password","fields":[{"field":"current","code":"password","message":"is not the right one"}]}}"""
                    |> .reason
                    |> Expect.equal "That is not your current password."
        , test "an answer that is not ours still says something" <|
            \_ -> Api.refusal 502 "<html>" |> Expect.equal { status = 502, reason = "Something went wrong. Try again.", fields = [] }
        , test "a field is found by its name" <|
            \_ ->
                List.map (\name -> Field.about name (Just (Api.refusal 422 twoFields))) [ "password", "email" ]
                    |> Expect.equal [ Just "must have at least 10 characters", Nothing ]
        ]


twoFields : String
twoFields =
    """{"error":{"status":422,"reason":"validation failed","fields":[{"field":"name","code":"taken","message":"is taken"},{"field":"password","code":"password","message":"must have at least 10 characters"}]}}"""
