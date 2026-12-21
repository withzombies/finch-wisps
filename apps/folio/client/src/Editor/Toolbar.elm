module Editor.Toolbar exposing (Model, Msg(..), init, update, view)

{-| Formatting buttons. It is one stop in the tab order. The arrow keys move
between the buttons inside, as in any toolbar.
-}

import Browser.Dom
import Dict
import Html exposing (Html, button, div, form, input, label, option, select, span, text)
import Html.Attributes exposing (attribute, class, disabled, id, placeholder, selected, tabindex, title, type_, value)
import Html.Events exposing (on, onClick, onFocus, onInput, onSubmit, preventDefaultOn, targetValue)
import Editor.Insert as Insert
import Icon
import Json.Decode as Decode
import Link
import Look exposing (Look)
import Ports
import Rich exposing (Action(..))
import Style
import Task


type alias Model =
    { focus : String, open : Maybe Menu }


type Menu
    = Colours String
    | LinkForm { address : String, problem : Maybe String }
    | Insertion Insert.Menu


init : Model
init =
    { focus = "bold", open = Nothing }


type Msg
    = Act Action
    | FocusOn String
    | Rested String
    | Focused
    | ToggleColours String
    | OpenLink
    | LinkTyped String
    | LinkSubmitted
    | OpenTable
    | OpenImage
    | InsertSaid Insert.Msg
    | CloseMenu
    | Undo
    | Redo


{-| Answers with an action to carry out on the selection.
-}
update : Msg -> Look -> Model -> ( Model, Cmd Msg, Maybe Action )
update msg look model =
    case msg of
        Act action ->
            ( { model | open = Nothing }
            , -- Only a menu takes the focus away from the text.
              if model.open == Nothing && not (isBlockChoice action) then
                Cmd.none

              else
                Ports.focusEditor
            , Just action
            )

        FocusOn name ->
            ( { model | focus = name }, focus ("tool-" ++ name), Nothing )

        Rested name ->
            ( { model | focus = name }, Cmd.none, Nothing )

        Focused ->
            ( model, Cmd.none, Nothing )

        ToggleColours name ->
            if model.open == Just (Colours name) then
                ( { model | open = Nothing }, Cmd.none, Nothing )

            else
                ( { model | open = Just (Colours name) }, focus ("swatch-" ++ name ++ "-none"), Nothing )

        OpenLink ->
            ( { model | open = Just (LinkForm { address = Maybe.withDefault "" (Dict.get "link" look.inline), problem = Nothing }) }
            , focus "link-address"
            , Nothing
            )

        LinkTyped address ->
            ( { model | open = Just (LinkForm { address = address, problem = Nothing }) }, Cmd.none, Nothing )

        LinkSubmitted ->
            case model.open of
                Just (LinkForm { address }) ->
                    if String.trim address == "" then
                        ( { model | open = Nothing }, Ports.focusEditor, Just (SetLink Nothing) )

                    else
                        case Link.normalise address of
                            Just good ->
                                ( { model | open = Nothing }, Ports.focusEditor, Just (SetLink (Just good)) )

                            Nothing ->
                                ( { model | open = Just (LinkForm { address = address, problem = Just "Enter a web address or an email address." }) }
                                , focus "link-address"
                                , Nothing
                                )

                _ ->
                    ( model, Cmd.none, Nothing )

        OpenTable ->
            openInsertion (Insert.tableMenu look) model

        OpenImage ->
            case Insert.imageMenu look of
                Just menu ->
                    openInsertion menu model

                Nothing ->
                    ( { model | open = Nothing }, Ports.chooseImage, Nothing )

        InsertSaid inner ->
            case model.open of
                Just (Insertion menu) ->
                    case Insert.update inner menu of
                        ( Just next, _ ) ->
                            ( { model | open = Just (Insertion next) }, Cmd.none, Nothing )

                        ( Nothing, action ) ->
                            ( { model | open = Nothing }, Ports.focusEditor, action )

                _ ->
                    ( model, Cmd.none, Nothing )

        CloseMenu ->
            ( { model | open = Nothing }, Ports.focusEditor, Nothing )

        Undo ->
            ( model, Cmd.none, Nothing )

        Redo ->
            ( model, Cmd.none, Nothing )


openInsertion : Insert.Menu -> Model -> ( Model, Cmd Msg, Maybe Action )
openInsertion menu model =
    case model.open of
        Just (Insertion _) ->
            ( { model | open = Nothing }, Ports.focusEditor, Nothing )

        _ ->
            ( { model | open = Just (Insertion menu) }, focus (Insert.first menu), Nothing )


isBlockChoice : Action -> Bool
isBlockChoice action =
    case action of
        SetBlock "block" _ ->
            True

        _ ->
            False


focus : String -> Cmd Msg
focus name =
    Task.attempt (\_ -> Focused) (Browser.Dom.focus name)


order : List String
order =
    [ "undo", "redo", "block", "bold", "italic", "underline", "strike", "code", "color", "highlight", "link", "image", "table", "bullet", "number", "outdent", "indent", "left", "center", "right", "justify" ]


view : { look : Look, canUndo : Bool, canRedo : Bool, mac : Bool } -> Model -> Html Msg
view { look, canUndo, canRedo, mac } model =
    let
        inline name title_ keys =
            tool mac model { name = name, label = title_, keys = keys, pressed = Just (Dict.member name look.inline), off = False } (Act (Toggle name))

        block name title_ keys =
            tool mac model { name = name, label = title_, keys = keys, pressed = Just (Dict.get "block" look.paragraph == Just name), off = False } (Act (ToggleBlock name))

        align name value title_ =
            tool mac
                model
                { name = name, label = title_, keys = "", pressed = Just (Dict.get "align" look.paragraph == value), off = False }
                (Act (SetBlock "align" value))

        plain name title_ keys off msg =
            tool mac model { name = name, label = title_, keys = keys, pressed = Nothing, off = off } msg

        menu name title_ =
            div [ class "tool-menu" ]
                (tool mac
                    model
                    { name = name, label = title_, keys = "", pressed = Just (Dict.member name look.inline), off = False }
                    (ToggleColours name)
                    :: (if model.open == Just (Colours name) then
                            [ swatches name (Dict.get name look.inline) ]

                        else
                            []
                       )
                )

        insertion name title_ on msg mine =
            div [ class "tool-menu" ]
                [ tool mac model { name = name, label = title_, keys = "", pressed = Just on, off = False } msg
                , case model.open of
                    Just (Insertion open) ->
                        if mine open then
                            Html.map InsertSaid (Insert.view (escaping Insert.Closed (Insert.Typed open)) look open)

                        else
                            text ""

                    _ ->
                        text ""
                ]

        isPictureMenu open =
            case open of
                Insert.Picture _ ->
                    True

                _ ->
                    False
    in
    div [ class "toolbar-row" ]
        [ div
            [ class "toolbar"
            , attribute "role" "toolbar"
            , attribute "aria-label" "Formatting"
            , attribute "aria-controls" "page"
            , preventDefaultOn "keydown" (arrowDecoder model.focus)
            ]
            [ group [ plain "undo" "Undo" "Mod+Z" (not canUndo) Undo, plain "redo" "Redo" "Mod+Shift+Z" (not canRedo) Redo ]
            , group [ styles model look ]
            , group
                [ inline "bold" "Bold" "Mod+B"
                , inline "italic" "Italic" "Mod+I"
                , inline "underline" "Underline" "Mod+U"
                , inline "strike" "Strikethrough" "Mod+Shift+X"
                , inline "code" "Code" "Mod+E"
                ]
            , group
                [ menu "color" "Text colour"
                , menu "highlight" "Highlight"
                , div [ class "tool-menu" ]
                    [ tool mac
                        model
                        { name = "link", label = "Link", keys = "Mod+K", pressed = Just (Dict.member "link" look.inline), off = False }
                        OpenLink
                    , case model.open of
                        Just (LinkForm state) ->
                            linkForm state (Dict.member "link" look.inline)

                        _ ->
                            text ""
                    ]
                , insertion "image" "Picture" (Dict.member "image" look.inline) OpenImage isPictureMenu
                , insertion "table" "Table" (look.table /= Nothing) OpenTable (not << isPictureMenu)
                ]
            , group
                [ block "bullet" "Bulleted list" "Mod+Shift+8"
                , block "number" "Numbered list" "Mod+Shift+7"
                , plain "outdent" "Decrease indent" "" (not (Dict.member "indent" look.paragraph)) (Act (Indent -1))
                , plain "indent" "Increase indent" "" False (Act (Indent 1))
                ]
            , group
                [ align "left" Nothing "Align left"
                , align "center" (Just "center") "Centre"
                , align "right" (Just "right") "Align right"
                , align "justify" (Just "justify") "Justify"
                ]
            ]
        ]


group : List (Html Msg) -> Html Msg
group =
    div [ class "tool-group" ]


type alias Tool =
    { name : String, label : String, keys : String, pressed : Maybe Bool, off : Bool }


tool : Bool -> Model -> Tool -> Msg -> Html Msg
tool mac model { name, label, keys, pressed, off } msg =
    button
        ([ type_ "button"
         , id ("tool-" ++ name)
         , class "tool"
         , attribute "aria-label" label
         , title
            (if keys == "" then
                label

             else
                label ++ " (" ++ keyNames mac keys ++ ")"
            )
         , tabindex (stop model name)
         , onClick msg
         , onFocus (Rested name)

         -- Keeps the selection in the text while the mouse is used.
         , preventDefaultOn "mousedown" (Decode.succeed ( Focused, True ))
         , attribute "aria-disabled"
            (if off then
                "true"

             else
                "false"
            )
         ]
            ++ (case pressed of
                    Just on ->
                        [ attribute "aria-pressed"
                            (if on then
                                "true"

                             else
                                "false"
                            )
                        ]

                    Nothing ->
                        []
               )
        )
        [ Icon.view name ]


keyNames : Bool -> String -> String
keyNames mac keys =
    if mac then
        keys |> String.replace "Mod+" "⌘" |> String.replace "Shift+" "⇧"

    else
        String.replace "Mod" "Ctrl" keys


stop : Model -> String -> Int
stop model name =
    if model.focus == name then
        0

    else
        -1


styles : Model -> Look -> Html Msg
styles model look =
    let
        now =
            Maybe.withDefault "" (Dict.get "block" look.paragraph)

        choice ( name, shown ) =
            option [ value name, selected (name == now) ] [ text shown ]

        choose name =
            Act
                (SetBlock "block"
                    (if name == "" then
                        Nothing

                     else
                        Just name
                    )
                )
    in
    select
        [ id "tool-block"
        , class "tool-select"
        , attribute "aria-label" "Paragraph style"
        , tabindex (stop model "block")
        , onFocus (Rested "block")
        , on "change" (Decode.map choose targetValue)
        ]
        (List.map choice
            [ ( "", "Text" ), ( "h1", "Heading 1" ), ( "h2", "Heading 2" ), ( "h3", "Heading 3" ), ( "quote", "Quote" ), ( "bullet", "Bulleted list" ), ( "number", "Numbered list" ), ( "code", "Code block" ) ]
        )


swatches : String -> Maybe String -> Html Msg
swatches name now =
    let
        swatch colour shown =
            button
                [ type_ "button"
                , id ("swatch-" ++ name ++ "-" ++ Maybe.withDefault "none" colour)
                , class ("swatch " ++ name ++ "-" ++ Maybe.withDefault "none" colour)
                , attribute "aria-pressed"
                    (if colour == now then
                        "true"

                     else
                        "false"
                    )
                , onClick (Act (Set name colour))
                ]
                [ span [ class "swatch-sample", attribute "aria-hidden" "true" ] [ text "A" ], text shown ]
    in
    div [ class "popover", onEscape ]
        (swatch Nothing "None"
            :: List.map (\each -> swatch (Just each) (colourName each)) Style.colours
        )


colourName : String -> String
colourName value =
    if value == "gray" then
        "Grey"

    else
        String.toUpper (String.left 1 value) ++ String.dropLeft 1 value


linkForm : { address : String, problem : Maybe String } -> Bool -> Html Msg
linkForm { address, problem } linked =
    form [ class "popover link-form", onSubmit LinkSubmitted, onEscape ]
        [ label [ Html.Attributes.for "link-address" ] [ text "Link to" ]
        , input
            [ id "link-address"
            , type_ "text"
            , attribute "inputmode" "url"
            , attribute "autocapitalize" "off"
            , attribute "spellcheck" "false"
            , placeholder "example.com"
            , value address
            , onInput LinkTyped
            ]
            []
        , case problem of
            Just reason ->
                span [ class "problem", attribute "role" "alert" ] [ text reason ]

            Nothing ->
                text ""
        , div [ class "row-end" ]
            [ if linked then
                button [ type_ "button", class "quiet", onClick (Act (SetLink Nothing)) ] [ text "Remove" ]

              else
                button [ type_ "button", class "quiet", onClick CloseMenu ] [ text "Cancel" ]
            , button [ type_ "submit", class "primary", disabled (String.trim address == "") ] [ text "Apply" ]
            ]
        ]


onEscape : Html.Attribute Msg
onEscape =
    escaping CloseMenu Focused


escaping : msg -> msg -> Html.Attribute msg
escaping close ignore =
    Html.Events.stopPropagationOn "keydown"
        (Decode.field "key" Decode.string
            |> Decode.andThen
                (\key ->
                    if key == "Escape" then
                        Decode.succeed ( close, True )

                    else if List.member key [ "ArrowLeft", "ArrowRight", "Home", "End" ] then
                        -- These belong to the field, not to the toolbar.
                        Decode.succeed ( ignore, True )

                    else
                        Decode.fail "not ours"
                )
        )


arrowDecoder : String -> Decode.Decoder ( Msg, Bool )
arrowDecoder current =
    let
        around =
            order ++ List.take 1 order

        next list =
            case list of
                a :: b :: rest ->
                    if a == current then
                        b

                    else
                        next (b :: rest)

                _ ->
                    current

        go key =
            case key of
                "ArrowRight" ->
                    Decode.succeed ( FocusOn (next around), True )

                "ArrowLeft" ->
                    Decode.succeed ( FocusOn (next (List.reverse around)), True )

                "Home" ->
                    Decode.succeed ( FocusOn "undo", True )

                "End" ->
                    Decode.succeed ( FocusOn "justify", True )

                _ ->
                    Decode.fail "not ours"
    in
    Decode.field "key" Decode.string |> Decode.andThen go
