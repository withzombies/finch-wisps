module Suggestions exposing (Suggestion, list, open, path, summary)

{-| Suggestions as the side panel shows them: what each would change, where, and
what people said about it. They are read from the marks on the text, so one is
gone from the list as soon as nothing of it is left.

Two people who suggest a change to the same words have made two suggestions.
Accepting one that removes the words also ends the other.

-}

import Claims exposing (Kind(..))
import Comments exposing (Message)
import Dict exposing (Dict)
import Json.Decode as Decode
import Set
import Text exposing (Drawing, Text)


{-| `looks` are the proposed changes of look. `at` is when it was begun, in
milliseconds since 1970.
-}
type alias Suggestion =
    { id : String
    , site : String
    , position : Int
    , added : String
    , removed : String
    , looks : List ( String, Maybe String )
    , at : Int
    , replies : List Message
    }


{-| The beginning of the names of its replies.
-}
path : String -> String
path id =
    "suggestion/" ++ id ++ "/reply"


{-| Open suggestions in the order of the text. `drawing` is `doc` as drawn.
-}
list : Drawing -> Text -> List Suggestion
list drawing doc =
    let
        note position text name value =
            case Claims.kindOf name of
                Nothing ->
                    identity

                Just ( kind, id ) ->
                    Dict.update id
                        (\known ->
                            let
                                found =
                                    Maybe.withDefault { id = id, site = Claims.suggester id, position = position, added = "", removed = "", looks = [], at = 0, replies = [] } known
                            in
                            Just
                                (case kind of
                                    Insertion ->
                                        { found | added = found.added ++ text }

                                    Removal ->
                                        { found | removed = found.removed ++ text }

                                    Formatting ->
                                        { found | looks = found.looks ++ List.filter (\each -> not (List.member each found.looks)) (Dict.toList (Claims.changeOf value)) }
                                )
                        )

        look piece ( at, found ) =
            ( at + piece.size, Dict.foldl (note at piece.text) found piece.attributes )

        ( size, inText ) =
            List.foldl look ( 0, Dict.empty ) drawing.pieces

        all =
            Dict.foldl (note size "") inText drawing.ending
    in
    if Dict.isEmpty all then
        []

    else
        let
            began =
                times doc

            spoken =
                Comments.messages "suggestion" (Text.records doc)
        in
        Dict.values all
            |> List.map (\each -> { each | at = Maybe.withDefault 0 (Dict.get each.id began), replies = Maybe.withDefault [] (Dict.get each.id spoken) })
            |> List.sortBy (\each -> ( each.position, each.id ))


{-| The names of suggestions that show in a drawing.
-}
open : Drawing -> List String
open drawing =
    (drawing.ending :: List.map .attributes drawing.pieces)
        |> List.concatMap (Dict.keys >> List.filterMap Claims.kindOf >> List.map Tuple.second)
        |> Set.fromList
        |> Set.toList


times : Text -> Dict String Int
times doc =
    let
        time value =
            case String.toInt value of
                Just at ->
                    at

                Nothing ->
                    Result.withDefault 0 (Decode.decodeString (Decode.field "at" Decode.int) value)
    in
    List.foldl
        (\mark found ->
            case ( Claims.kindOf mark.name, mark.value ) of
                ( Just ( _, id ), Just value ) ->
                    -- An undone suggestion comes back without its time.
                    case ( time value, Dict.get id found ) of
                        ( 0, _ ) ->
                            found

                        ( at, Just known ) ->
                            Dict.insert id (min at known) found

                        ( at, Nothing ) ->
                            Dict.insert id at found

                _ ->
                    found
        )
        Dict.empty
        (Text.marks doc)


{-| What accepting it would do, as a few words and the text they are about.
-}
summary : Suggestion -> List ( String, String )
summary suggestion =
    (case ( suggestion.removed, suggestion.added ) of
        ( "", "" ) ->
            []

        ( "", added ) ->
            [ ( "Add", added ) ]

        ( removed, "" ) ->
            [ ( "Delete", removed ) ]

        ( removed, added ) ->
            [ ( "Replace", removed ), ( "with", added ) ]
    )
        ++ (if List.isEmpty suggestion.looks then
                []

            else
                [ ( "Format", String.join ", " (List.map describe suggestion.looks) ) ]
           )


describe : ( String, Maybe String ) -> String
describe ( name, value ) =
    case ( name, value ) of
        ( "bold", Just _ ) ->
            "bold"

        ( "italic", Just _ ) ->
            "italic"

        ( "underline", Just _ ) ->
            "underline"

        ( "strike", Just _ ) ->
            "strikethrough"

        ( "code", Just _ ) ->
            "code"

        ( "color", Just colour ) ->
            shade colour ++ " text"

        ( "highlight", Just colour ) ->
            shade colour ++ " highlight"

        ( "link", Just address ) ->
            "link to " ++ address

        ( "align", Just side ) ->
            "align " ++ shade side

        ( "align", Nothing ) ->
            "align left"

        ( "indent", Just level ) ->
            "indent " ++ level

        ( "indent", Nothing ) ->
            "no indent"

        ( "block", Just block ) ->
            Dict.get block blocks |> Maybe.withDefault block

        ( "block", Nothing ) ->
            "plain paragraph"

        ( "color", Nothing ) ->
            "no text colour"

        ( "strike", Nothing ) ->
            "no strikethrough"

        ( other, Nothing ) ->
            "no " ++ other

        ( other, Just setting ) ->
            other ++ " " ++ setting


shade : String -> String
shade word =
    case word of
        "gray" ->
            "grey"

        "center" ->
            "centre"

        _ ->
            word


blocks : Dict String String
blocks =
    Dict.fromList
        [ ( "h1", "heading 1" ), ( "h2", "heading 2" ), ( "h3", "heading 3" ), ( "quote", "quote" ), ( "bullet", "bulleted list" ), ( "number", "numbered list" ), ( "code", "code block" ) ]
