module Editor.Remarks exposing (Context, Model, Msg(..), Outcome(..), init, open, replyForm, start, update, view, viewMessage)

{-| The comments panel. Comments are written by other people, so they are only
ever shown as text.
-}

import Access exposing (Person)
import Browser.Dom
import Comments exposing (Message, Place, Thread)
import Dict exposing (Dict)
import Html exposing (Html, article, button, div, footer, form, h2, h3, header, label, li, ol, p, section, span, text, textarea)
import Html.Attributes exposing (attribute, class, classList, disabled, for, id, rows, type_, value)
import Html.Events exposing (custom, onClick, onInput, onSubmit)
import Icon
import Json.Decode as Decode
import Operation exposing (Edge, Operation)
import Task
import Text exposing (Text)
import When exposing (Clock)


{-| `drafts` holds what is being typed: replies by the path of
their conversation, and changes to a
message by its key.
-}
type alias Model =
    { new : Maybe Draft, drafts : Dict String String, editing : Maybe String, active : Maybe String, showResolved : Bool }


type alias Draft =
    { from : Edge, to : Edge, quote : String, text : String }


init : Model
init =
    { new = Nothing, drafts = Dict.empty, editing = Nothing, active = Nothing, showResolved = False }


type Msg
    = Typed String
    | Submit
    | Cancel
    | ReplyTyped String String
    | Reply String
    | EditStarted Message
    | Edited Message
    | Deleted Message
    | Resolved String Bool
    | Chose String
    | ShowResolved Bool
    | Focused


{-| What the page must do: change the document, or show a comment's place.
-}
type Outcome
    = None
    | Change (String -> Text -> ( Text, List Operation ))
    | Reveal String
    | Finished


{-| Begin writing about the text between two edges. Words already typed move
to the new place.
-}
start : Edge -> Edge -> String -> Model -> ( Model, Cmd Msg )
start from to quote model =
    ( { model | new = Just { from = from, to = to, quote = quote, text = Maybe.withDefault "" (Maybe.map .text model.new) }, active = Nothing }, focus "new-comment" )


{-| Show a thread that was picked in the text.
-}
open : String -> Model -> Model
open thread model =
    { model | active = Just thread }


focus : String -> Cmd Msg
focus name =
    Task.attempt (\_ -> Focused) (Browser.Dom.focus name)


{-| `now` stamps new messages.
-}
update : Int -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update now msg model =
    case msg of
        Typed words ->
            ( { model | new = Maybe.map (\draft -> { draft | text = words }) model.new }, Cmd.none, None )

        Submit ->
            case model.new of
                Just draft ->
                    if String.trim draft.text == "" then
                        ( model, Cmd.none, None )

                    else
                        ( { model | new = Nothing }
                        , Cmd.none
                        , Change
                            (\site doc ->
                                Comments.start site { from = draft.from, to = draft.to, text = String.trim draft.text, at = now } doc
                                    |> Tuple.second
                            )
                        )

                Nothing ->
                    ( model, Cmd.none, None )

        Cancel ->
            ( { model | new = Nothing, editing = Nothing }, Cmd.none, Finished )

        ReplyTyped key words ->
            ( { model | drafts = Dict.insert key words model.drafts }, Cmd.none, None )

        Reply under ->
            said under
                model
                (\words -> Change (\site -> Comments.reply site under { text = words, at = now }))

        EditStarted message ->
            ( { model | editing = Just message.key, drafts = Dict.insert message.key message.text model.drafts }
            , focus ("edit-" ++ message.key)
            , None
            )

        Edited message ->
            said message.key { model | editing = Nothing } (\words -> Change (\site -> Comments.edit site message words))

        Deleted message ->
            ( model, Cmd.none, Change (\site -> Comments.delete site message) )

        Resolved thread done ->
            ( { model | active = Nothing }, Cmd.none, Change (\site -> Comments.resolve site thread done) )

        Chose thread ->
            ( { model | active = Just thread }, Cmd.none, Reveal thread )

        ShowResolved shown ->
            ( { model | showResolved = shown }, Cmd.none, None )

        Focused ->
            ( model, Cmd.none, None )


said : String -> Model -> (String -> Outcome) -> ( Model, Cmd Msg, Outcome )
said key model outcome =
    case String.trim (Maybe.withDefault "" (Dict.get key model.drafts)) of
        "" ->
            ( model, Cmd.none, None )

        words ->
            ( { model | drafts = Dict.remove key model.drafts }, Cmd.none, outcome words )


type alias Context =
    { threads : List Thread
    , places : Dict String Place
    , person : String -> Person
    , mine : String -> Bool
    , canComment : Bool
    , clock : Clock
    }


view : Context -> Model -> Html Msg
view context model =
    let
        order thread =
            Dict.get thread.id context.places |> Maybe.map .position |> Maybe.withDefault 1000000000

        ( closed, live ) =
            List.partition .resolved (List.sortBy order context.threads)
    in
    div [ class "remarks" ]
        [ case model.new of
            Just draft ->
                newForm draft

            Nothing ->
                text ""
        , if List.isEmpty live && model.new == Nothing then
            p [ class "hint" ]
                [ text
                    (if context.canComment then
                        "No open comments. Select some text, then choose Comment to start one."

                     else
                        "No open comments."
                    )
                ]

          else
            text ""
        , div [] (List.map (viewThread context model) live)
        , if List.isEmpty closed then
            text ""

          else
            section [ class "resolved" ]
                (button
                    [ type_ "button"
                    , class "quiet"
                    , attribute "aria-expanded"
                        (if model.showResolved then
                            "true"

                         else
                            "false"
                        )
                    , onClick (ShowResolved (not model.showResolved))
                    ]
                    [ text (String.fromInt (List.length closed) ++ " resolved") ]
                    :: (if model.showResolved then
                            List.map (viewThread context model) closed

                        else
                            []
                       )
                )
        ]


newForm : Draft -> Html Msg
newForm draft =
    form [ class "thread active", onSubmit Submit ]
        [ p [ class "quote" ] [ text (short draft.quote) ]
        , label [ class "hidden", for "new-comment" ] [ text "New comment" ]
        , writing "new-comment" "Comment" draft.text Typed Submit
        , div [ class "row-end" ]
            [ button [ type_ "button", class "quiet", onClick Cancel ] [ text "Cancel" ]
            , button [ type_ "submit", class "primary", disabled (String.trim draft.text == "") ] [ text "Comment" ]
            ]
        ]


writing : String -> String -> String -> (String -> Msg) -> Msg -> Html Msg
writing name hint words typed submit =
    textarea
        [ id name
        , rows 2
        , Html.Attributes.maxlength 10000
        , Html.Attributes.placeholder hint
        , value words
        , onInput typed
        , custom "keydown"
            (Decode.map3 (\key meta ctrl -> key == "Enter" && (meta || ctrl))
                (Decode.field "key" Decode.string)
                (Decode.field "metaKey" Decode.bool)
                (Decode.field "ctrlKey" Decode.bool)
                |> Decode.andThen
                    (\send ->
                        if send then
                            Decode.succeed { message = submit, stopPropagation = True, preventDefault = True }

                        else
                            Decode.fail "just typing"
                    )
            )
        ]
        []


viewThread : Context -> Model -> Thread -> Html Msg
viewThread context model thread =
    article [ class "thread", classList [ ( "active", model.active == Just thread.id ) ], id ("thread-" ++ thread.id) ]
        [ case Dict.get thread.id context.places of
            Just place ->
                button [ type_ "button", class "quote", onClick (Chose thread.id), attribute "aria-label" ("Show in the text: " ++ short place.quote) ]
                    [ text (short place.quote) ]

            Nothing ->
                p [ class "quote gone" ] [ text "The text was deleted, or has many newer comments" ]
        , ol [ class "messages" ] (List.map (viewMessage context model) thread.messages)
        , if context.canComment then
            footer []
                [ if thread.resolved then
                    text ""

                  else
                    replyForm model (Comments.path thread.id)
                , button [ type_ "button", class "quiet", onClick (Resolved thread.id (not thread.resolved)) ]
                    [ text
                        (if thread.resolved then
                            "Reopen"

                         else
                            "Resolve"
                        )
                    ]
                ]

          else
            text ""
        ]


{-| A place to answer in the conversation kept under a path.
-}
replyForm : Model -> String -> Html Msg
replyForm model under =
    let
        reply =
            Maybe.withDefault "" (Dict.get under model.drafts)

        name =
            "reply-" ++ under
    in
    form [ onSubmit (Reply under) ]
        [ label [ class "hidden", for name ] [ text "Reply" ]
        , writing name "Reply" reply (ReplyTyped under) (Reply under)
        , if String.trim reply == "" then
            text ""

          else
            div [ class "row-end" ] [ button [ type_ "submit", class "primary" ] [ text "Reply" ] ]
        ]


viewMessage : Context -> Model -> Message -> Html Msg
viewMessage context model message =
    let
        field =
            "edit-" ++ message.key
    in
    li []
        [ header []
            [ span [ class "who" ] [ text (context.person message.site).display ]
            , span [ class "when" ]
                [ text
                    (When.ago context.clock message.at
                        ++ (if message.edited then
                                ", edited"

                            else
                                ""
                           )
                    )
                ]
            ]
        , if model.editing == Just message.key then
            form [ onSubmit (Edited message) ]
                [ label [ class "hidden", for field ] [ text "Edit comment" ]
                , writing field "" (Maybe.withDefault "" (Dict.get message.key model.drafts)) (ReplyTyped message.key) (Edited message)
                , div [ class "row-end" ]
                    [ button [ type_ "button", class "quiet", onClick Cancel ] [ text "Cancel" ]
                    , button [ type_ "submit", class "primary" ] [ text "Save" ]
                    ]
                ]

          else
            p [ class "words" ] [ text message.text ]
        , if context.mine message.site && context.canComment && model.editing /= Just message.key then
            div [ class "own" ]
                [ button [ type_ "button", class "quiet", onClick (EditStarted message) ] [ text "Edit" ]
                , button [ type_ "button", class "quiet", onClick (Deleted message) ] [ text "Delete" ]
                ]

          else
            text ""
        ]


short : String -> String
short quote =
    let
        line =
            String.join " " (String.words (String.replace "￼" " [picture] " quote))
    in
    if String.length line > 90 then
        String.trimRight (String.left 90 line) ++ "…"

    else
        line
