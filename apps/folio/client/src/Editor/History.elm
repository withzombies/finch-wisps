module Editor.History exposing (Model, Msg(..), Outcome(..), activity, init, load, loadActivity, previewing, update, view)

{-| Revision history and the activity list. Both come from the server's log.
-}

import Access exposing (Person)
import Api exposing (Event, Problem, Revision)
import Html exposing (Html, button, div, h3, li, ol, p, span, text)
import Html.Attributes exposing (attribute, class, type_)
import Html.Events exposing (onClick)
import Json.Decode as Decode
import Restore
import When exposing (Clock)


type alias Model =
    { document : String
    , revisions : List Revision
    , events : List Event
    , loaded : Bool
    , problem : Maybe Problem
    , chosen : Maybe Revision
    , preview : Maybe ( Int, Restore.Revision )
    }


init : String -> Model
init document =
    { document = document, revisions = [], events = [], loaded = False, problem = Nothing, chosen = Nothing, preview = Nothing }


load : Model -> Cmd Msg
load model =
    Api.revisions model.document GotRevisions


loadActivity : Model -> Cmd Msg
loadActivity model =
    Api.activity model.document GotActivity


{-| The revision on screen instead of the live document.
-}
previewing : Model -> Maybe Revision
previewing model =
    model.chosen


type Msg
    = GotRevisions (Result Problem (List Revision))
    | GotActivity (Result Problem (List Event))
    | Chose Revision
    | GotPreview Int (Result Problem Restore.Revision)
    | Back
    | RestorePressed


type Outcome
    = None
    | Restored Restore.Revision


update : Msg -> Model -> ( Model, Cmd Msg, Outcome )
update msg model =
    case msg of
        GotRevisions (Ok revisions) ->
            ( { model | revisions = revisions, loaded = True, problem = Nothing }, Cmd.none, None )

        GotRevisions (Err problem) ->
            ( { model | problem = Just problem }, Cmd.none, None )

        GotActivity (Ok events) ->
            ( { model | events = events, loaded = True, problem = Nothing }, Cmd.none, None )

        GotActivity (Err problem) ->
            ( { model | problem = Just problem }, Cmd.none, None )

        Chose revision ->
            ( { model | chosen = Just revision, preview = Nothing, problem = Nothing }
            , Api.revision model.document revision.position (GotPreview revision.position)
            , None
            )

        GotPreview position (Ok content) ->
            if Maybe.map .position model.chosen == Just position then
                ( { model | preview = Just ( position, content ) }, Cmd.none, None )

            else
                ( model, Cmd.none, None )

        GotPreview _ (Err problem) ->
            ( { model | problem = Just problem, chosen = Nothing }, Cmd.none, None )

        Back ->
            ( { model | chosen = Nothing, preview = Nothing }, Cmd.none, None )

        RestorePressed ->
            case model.preview of
                Just ( _, content ) ->
                    ( { model | chosen = Nothing, preview = Nothing }, Cmd.none, Restored content )

                Nothing ->
                    ( model, Cmd.none, None )


view : Clock -> Model -> Html Msg
view clock model =
    let
        item revision =
            li []
                [ button
                    [ type_ "button"
                    , class "revision"
                    , attribute "aria-pressed"
                        (if model.chosen == Just revision then
                            "true"

                         else
                            "false"
                        )
                    , onClick (Chose revision)
                    ]
                    [ span [ class "who" ] [ text (span_ clock revision) ]
                    , span [ class "when" ] [ text (String.join ", " (List.map .display revision.people)) ]
                    ]
                ]
    in
    div []
        (trouble model "Nothing has been written yet." (List.isEmpty model.revisions)
            :: byDay clock .ended item (List.reverse model.revisions)
        )


span_ : Clock -> Revision -> String
span_ clock revision =
    let
        ( began, ended ) =
            ( When.time clock revision.began, When.time clock revision.ended )
    in
    if began == ended then
        ended

    else
        began ++ " to " ++ ended


trouble : Model -> String -> Bool -> Html msg
trouble model nothing empty =
    case model.problem of
        Just problem ->
            p [ class "problem", attribute "role" "alert" ] [ text problem.reason ]

        Nothing ->
            if not model.loaded then
                p [ class "hint" ] [ text "Loading…" ]

            else if empty then
                p [ class "hint" ] [ text nothing ]

            else
                text ""


byDay : Clock -> (a -> Int) -> (a -> Html msg) -> List a -> List (Html msg)
byDay clock at item list =
    let
        add each groups =
            case groups of
                ( name, members ) :: rest ->
                    if name == When.day clock (at each) then
                        ( name, each :: members ) :: rest

                    else
                        ( When.day clock (at each), [ each ] ) :: groups

                [] ->
                    [ ( When.day clock (at each), [ each ] ) ]
    in
    List.foldl add [] list
        |> List.reverse
        |> List.concatMap (\( name, members ) -> [ h3 [] [ text name ], ol [ class "log" ] (List.reverse (List.map item members)) ])


activity : Clock -> Model -> Html msg
activity clock model =
    let
        item event =
            li []
                [ span [ class "who" ] [ text event.person.display ]
                , text (" " ++ happened event)
                , span [ class "when" ] [ text (When.time clock event.at) ]
                , case said event of
                    Just words ->
                        p [ class "words" ] [ text words ]

                    Nothing ->
                        text ""
                ]
    in
    div []
        (trouble model "Nothing has happened yet." (List.isEmpty model.events)
            :: byDay clock .at item (List.reverse model.events)
        )


happened : Event -> String
happened event =
    case event.kind of
        "edited" ->
            "edited the text"

        "suggested" ->
            "suggested a change"

        "accepted" ->
            "accepted a suggestion"

        "rejected" ->
            "rejected a suggestion"

        "withdrawn" ->
            "withdrew a suggestion"

        "commented" ->
            "commented"

        "resolved" ->
            "resolved a comment"

        "reopened" ->
            "reopened a comment"

        "renamed" ->
            "renamed it to “" ++ event.detail ++ "”"

        "created" ->
            "created the document"

        "shared" ->
            "shared it with " ++ event.detail

        "unshared" ->
            "removed " ++ event.detail

        "link" ->
            case event.detail of
                "" ->
                    "closed the link"

                role ->
                    "let anyone with the link open it as " ++ role

        "undone" ->
            "made changes after losing access, which were not kept"

        other ->
            other


{-| The words of a comment. The log holds the record as it was written.
-}
said : Event -> Maybe String
said event =
    if event.kind == "commented" then
        Decode.decodeString (Decode.field "text" Decode.string) event.detail |> Result.toMaybe

    else
        Nothing
