module Editor.History exposing (Model, Msg(..), Outcome(..), bar, init, load, loadActivity, preview, previewing, update, view)

{-| Version history and the activity list. Both come from the server's log,
apart from the names of versions, which are records of the document itself.
-}

import Api exposing (Event, Problem)
import Editor.Days exposing (byDay, trouble)
import Editor.Surface as Surface
import Html exposing (Html, button, div, form, h3, input, label, li, ol, p, span, text, ul)
import Html.Attributes exposing (attribute, checked, class, for, id, maxlength, type_, value)
import Html.Events exposing (onCheck, onClick, onInput, onSubmit)
import Icon
import Operation exposing (Operation, Version)
import Past exposing (Comparison, Moment, Named)
import Text exposing (Text)
import When exposing (Clock)


{-| `opened` is the version whose steps are listed, by when it ended.
`serial` counts previews, so that an answer to an earlier one is not shown.
-}
type alias Model =
    { document : String
    , moments : List Moment
    , events : List Event
    , loaded : Bool
    , problem : Maybe Problem
    , opened : Maybe { ended : Int, steps : Maybe (List Moment) }
    , chosen : Maybe Choice
    , serial : Int
    , shown : Maybe Comparison
    , changes : Bool
    , naming : Maybe String
    }


{-| What is on screen instead of the live document. Without a `base` there is
nothing to compare it with.
-}
type alias Choice =
    { version : Version, ended : Int, base : Maybe Version, name : Maybe Named }


init : String -> Model
init document =
    { document = document
    , moments = []
    , events = []
    , loaded = False
    , problem = Nothing
    , opened = Nothing
    , chosen = Nothing
    , serial = 0
    , shown = Nothing
    , changes = True
    , naming = Nothing
    }


load : Model -> Cmd Msg
load model =
    Api.moments model.document GotMoments


loadActivity : Model -> Cmd Msg
loadActivity model =
    Api.activity model.document GotActivity


previewing : Model -> Bool
previewing model =
    model.chosen /= Nothing


type Msg
    = GotMoments (Result Problem (List Moment))
    | GotActivity (Result Problem (List Event))
    | Opened Moment (Maybe Version)
    | GotSteps Int (Result Problem (List Moment))
    | Chose Choice
    | GotShown Int (Result Problem Comparison)
    | ChangesTicked Bool
    | NamePressed
    | NameTyped String
    | NameDone
    | NameLeft
    | Unnamed Named
    | Back
    | RestorePressed


type Outcome
    = None
    | Restored Comparison
    | Change (String -> Text -> ( Text, List Operation ))


update : Msg -> Model -> ( Model, Cmd Msg, Outcome )
update msg model =
    case msg of
        GotMoments (Ok moments) ->
            ( { model | moments = moments, loaded = True, problem = Nothing }, Cmd.none, None )

        GotMoments (Err problem) ->
            ( { model | problem = Just problem }, Cmd.none, None )

        GotActivity (Ok events) ->
            ( { model | events = events, loaded = True, problem = Nothing }, Cmd.none, None )

        GotActivity (Err problem) ->
            ( { model | problem = Just problem }, Cmd.none, None )

        Opened moment base ->
            if Maybe.map .ended model.opened == Just moment.ended then
                ( { model | opened = Nothing }, Cmd.none, None )

            else
                ( { model | opened = Just { ended = moment.ended, steps = Nothing } }
                , Api.steps model.document { base = Maybe.withDefault Past.none base, version = moment.version } (GotSteps moment.ended)
                , None
                )

        GotSteps ended (Ok steps) ->
            if Maybe.map .ended model.opened == Just ended then
                ( { model | opened = Just { ended = ended, steps = Just steps } }, Cmd.none, None )

            else
                ( model, Cmd.none, None )

        GotSteps _ (Err problem) ->
            ( { model | problem = Just problem, opened = Nothing }, Cmd.none, None )

        Chose target ->
            ( { model | chosen = Just target, shown = Nothing, serial = model.serial + 1, naming = Nothing, problem = Nothing }
            , Api.compare model.document { base = target.base, version = target.version } (GotShown (model.serial + 1))
            , None
            )

        GotShown serial (Ok shown) ->
            if serial == model.serial && previewing model then
                ( { model | shown = Just shown }, Cmd.none, None )

            else
                ( model, Cmd.none, None )

        GotShown _ (Err problem) ->
            ( { model | problem = Just problem, chosen = Nothing }, Cmd.none, None )

        ChangesTicked wanted ->
            -- The serial also names what the preview shows.
            ( { model | changes = wanted, serial = model.serial + 1 }, Cmd.none, None )

        NamePressed ->
            ( { model | naming = Just (model.chosen |> Maybe.andThen .name |> Maybe.map .name |> Maybe.withDefault "") }, Cmd.none, None )

        NameTyped words ->
            ( { model | naming = Just words }, Cmd.none, None )

        NameLeft ->
            ( { model | naming = Nothing }, Cmd.none, None )

        NameDone ->
            case ( model.chosen, String.trim (Maybe.withDefault "" model.naming) ) of
                ( Just _, "" ) ->
                    ( { model | naming = Nothing }, Cmd.none, None )

                ( Just target, words ) ->
                    ( { model | naming = Nothing }
                    , Cmd.none
                    , Change
                        (case target.name of
                            Just old ->
                                Past.rename old words

                            Nothing ->
                                Past.name target words
                        )
                    )

                ( Nothing, _ ) ->
                    ( model, Cmd.none, None )

        Unnamed old ->
            ( close model, Cmd.none, Change (Past.unname old) )

        Back ->
            ( close model, Cmd.none, None )

        RestorePressed ->
            case model.shown of
                Just shown ->
                    ( close model, Cmd.none, Restored shown )

                Nothing ->
                    ( model, Cmd.none, None )


close : Model -> Model
close model =
    { model | chosen = Nothing, shown = Nothing, naming = Nothing }



-- THE PANEL


view : Clock -> List Named -> Model -> Html Msg
view clock names model =
    let
        before =
            Nothing :: List.map (.version >> Just) model.moments

        -- Each version beside the one it is compared with.
        listed =
            List.map2 (\base moment -> { base = Just (Maybe.withDefault Past.none base), moment = moment, ended = moment.ended }) before model.moments
    in
    div []
        ((if List.isEmpty names then
            text ""

          else
            div [ class "named" ] [ h3 [] [ text "Named" ], ul [ class "log" ] (List.map (nameItem clock model) names) ]
         )
            :: trouble model "Nothing has been written yet." (List.isEmpty model.moments)
            :: byDay clock .ended (item clock model) (List.reverse listed)
        )


nameItem : Clock -> Model -> Named -> Html Msg
nameItem clock model each =
    li []
        [ entry model
            { version = each.version, ended = each.at, base = Nothing, name = Just each }
            each.name
            (When.ago clock each.at)
        ]


item : Clock -> Model -> { base : Maybe Version, moment : Moment, ended : Int } -> Html Msg
item clock model { base, moment } =
    let
        open =
            Maybe.map .ended model.opened == Just moment.ended

        steps =
            model.opened |> Maybe.andThen .steps |> Maybe.withDefault []
    in
    li []
        [ div [ class "row version" ]
            [ choice clock model base moment
            , button
                [ type_ "button"
                , class "tool"
                , attribute "aria-expanded" (yes open)
                , attribute "aria-label" ("Steps of " ++ period clock moment)
                , onClick (Opened moment base)
                ]
                [ Icon.view "steps" ]
            ]
        , if not open then
            text ""

          else if List.isEmpty steps then
            p [ class "hint" ] [ text "Loading…" ]

          else
            ol [ class "steps" ]
                (List.map2 (\from step -> li [] [ choice clock model from step ]) (base :: List.map (.version >> Just) steps) steps
                    |> List.reverse
                )
        ]


choice : Clock -> Model -> Maybe Version -> Moment -> Html Msg
choice clock model base moment =
    entry model
        { version = moment.version, ended = moment.ended, base = base, name = Nothing }
        (period clock moment)
        (String.join ", " (List.map .display moment.people))


entry : Model -> Choice -> String -> String -> Html Msg
entry model target title detail =
    button
        [ type_ "button"
        , class "revision"
        , attribute "aria-pressed" (yes (Maybe.map (\now -> ( now.version, now.base )) model.chosen == Just ( target.version, target.base )))
        , onClick (Chose target)
        ]
        [ span [ class "who" ] [ text title ]
        , span [ class "when" ] [ text detail ]
        ]


yes : Bool -> String
yes true =
    if true then
        "true"

    else
        "false"


period : Clock -> Moment -> String
period clock moment =
    let
        ( began, ended ) =
            ( When.time clock moment.began, When.time clock moment.ended )
    in
    if began == ended then
        ended

    else
        began ++ " to " ++ ended



-- THE VERSION ON SCREEN


{-| In place of the toolbar while a version is on screen.
-}
bar : Clock -> Bool -> Model -> Html Msg
bar clock editing model =
    let
        title =
            case model.chosen |> Maybe.andThen .name of
                Just name ->
                    name.name

                Nothing ->
                    "Version from " ++ When.ago clock (model.chosen |> Maybe.map .ended |> Maybe.withDefault 0)

        comparing =
            Maybe.andThen .base model.chosen /= Nothing

        when condition html =
            if condition then
                html

            else
                text ""

        small label_ msg =
            button [ type_ "button", class "secondary", onClick msg ] [ text label_ ]
    in
    case model.naming of
        Just words ->
            form [ class "toolbar-row preview-bar", attribute "aria-label" "Name this version", onSubmit NameDone ]
                [ label [ for "version-name" ] [ text "Name" ]
                , input [ id "version-name", type_ "text", maxlength 100, value words, onInput NameTyped ] []
                , button [ type_ "submit", class "primary" ] [ text "Save name" ]
                , small "Cancel" NameLeft
                ]

        Nothing ->
            div [ class "toolbar-row preview-bar", attribute "role" "region", attribute "aria-label" "Old version" ]
                [ p [] [ text title ]
                , when comparing
                    (label [ class "tick" ]
                        [ input [ type_ "checkbox", checked model.changes, onCheck ChangesTicked ] []
                        , text "Show changes"
                        ]
                    )
                , when editing
                    (small
                        (if Maybe.andThen .name model.chosen == Nothing then
                            "Name this version"

                         else
                            "Rename"
                        )
                        NamePressed
                    )
                , when editing (model.chosen |> Maybe.andThen .name |> Maybe.map (Unnamed >> small "Remove name") |> Maybe.withDefault (text ""))
                , small "Back" Back
                , when editing (button [ type_ "button", class "primary", onClick RestorePressed ] [ text "Restore this version" ])
                ]


preview : Model -> Html Msg
preview model =
    case ( model.chosen, model.shown ) of
        ( Just chosen, Just shown ) ->
            let
                changes =
                    model.changes && chosen.base /= Nothing
            in
            div [ class "sheet preview" ]
                [ if changes then
                    case Past.summary shown of
                        [] ->
                            text ""

                        lines ->
                            ul [ class "summary", attribute "aria-label" "Changes since the version before" ]
                                (List.map (\line -> li [] [ text line ]) lines)

                  else
                    text ""
                , Surface.preview model.serial changes shown
                ]

        ( Just _, Nothing ) ->
            div [ class "sheet preview" ] [ p [ class "hint", attribute "role" "status" ] [ text "Loading…" ] ]

        ( Nothing, _ ) ->
            text ""
