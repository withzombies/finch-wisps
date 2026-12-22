module Editor.Insert exposing (Menu(..), Msg(..), first, imageMenu, isPicture, isTable, noteMenu, tableMenu, update, view)

{-| The toolbar's menus for pictures and tables. Each button does something
different when the caret is already in a table or a picture is selected.
-}

import Dict
import Html exposing (Html, button, div, form, input, label, p, text)
import Html.Attributes exposing (attribute, class, for, id, maxlength, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit)
import Look exposing (Look)
import Rich exposing (Action(..), Command(..))


type Menu
    = Size { rows : String, columns : String }
    | Cells
    | Picture { alt : String, width : String }
    | Note


type Msg
    = Typed Menu
    | Chose Action
    | Submitted
    | Closed


tableMenu : Look -> Menu
tableMenu look =
    if look.table == Nothing then
        Size { rows = "3", columns = "3" }

    else
        Cells


{-| Without a picture selected there is nothing to describe, and the button asks
for a file instead.
-}
imageMenu : Look -> Maybe Menu
imageMenu look =
    if Dict.member "image" look.inline then
        Just
            (Picture
                { alt = Maybe.withDefault "" (Dict.get "alt" look.inline)
                , width = Maybe.withDefault "" (Dict.get "width" look.inline)
                }
            )

    else
        Nothing


noteMenu : Menu
noteMenu =
    Note


isPicture : Menu -> Bool
isPicture shown =
    case shown of
        Picture _ ->
            True

        _ ->
            False


isTable : Menu -> Bool
isTable shown =
    not (isPicture shown) && shown /= Note


{-| The id of what gets the focus when a menu opens.
-}
first : Menu -> String
first shown =
    case shown of
        Size _ ->
            "table-rows"

        Cells ->
            "table-row-above"

        Picture _ ->
            "picture-alt"

        Note ->
            "note-foot"


{-| The menu to show next, and what to do.
-}
update : Msg -> Menu -> ( Maybe Menu, Maybe Action )
update msg shown =
    case ( msg, shown ) of
        ( Typed next, _ ) ->
            ( Just next, Nothing )

        ( Chose action, _ ) ->
            ( Nothing, Just action )

        ( Submitted, Size { rows, columns } ) ->
            ( Nothing, Just (InsertTable { rows = number 1 100 rows, columns = number 1 20 columns }) )

        ( Submitted, Picture { alt, width } ) ->
            ( Nothing
            , Just
                (SetPicture
                    { alt = nonEmpty (String.join " " (String.words (String.left 500 alt)))
                    , width = Maybe.map (clamp 16 4000 >> String.fromInt) (String.toInt (String.trim width))
                    }
                )
            )

        _ ->
            ( Nothing, Nothing )


number : Int -> Int -> String -> Int
number least most words =
    clamp least most (Maybe.withDefault least (String.toInt (String.trim words)))


nonEmpty : String -> Maybe String
nonEmpty words =
    if words == "" then
        Nothing

    else
        Just words


view : Html.Attribute Msg -> Look -> Menu -> Html Msg
view onEscape look shown =
    case shown of
        Size size ->
            form [ class "popover link-form", onSubmit Submitted, onEscape ]
                [ div [ class "row" ]
                    [ field "table-rows" "Rows" [ type_ "number", Html.Attributes.min "1", Html.Attributes.max "100" ] size.rows (\words -> Typed (Size { size | rows = words }))
                    , field "table-columns" "Columns" [ type_ "number", Html.Attributes.min "1", Html.Attributes.max "20" ] size.columns (\words -> Typed (Size { size | columns = words }))
                    ]
                , buttons "Insert table"
                ]

        Cells ->
            div [ class "popover", onEscape ]
                (List.map choice
                    [ ( "table-row-above", "Insert row above", RowAbove )
                    , ( "table-row-below", "Insert row below", RowBelow )
                    , ( "table-column-left", "Insert column left", ColumnLeft )
                    , ( "table-column-right", "Insert column right", ColumnRight )
                    ]
                    ++ [ button
                            [ type_ "button"
                            , class "menu-item"
                            , attribute "aria-pressed"
                                (if Maybe.map .header look.table == Just True then
                                    "true"

                                 else
                                    "false"
                                )
                            , onClick (Chose (Table HeaderRow))
                            ]
                            [ text "Header row" ]
                       ]
                    ++ List.map choice
                        [ ( "table-delete-row", "Delete row", DeleteRows )
                        , ( "table-delete-column", "Delete column", DeleteColumns )
                        , ( "table-delete", "Delete table", DeleteTable )
                        ]
                )

        Picture picture ->
            form [ class "popover link-form", onSubmit Submitted, onEscape ]
                [ field "picture-alt" "Description" [ type_ "text", maxlength 500 ] picture.alt (\words -> Typed (Picture { picture | alt = words }))
                , p [ class "hint" ] [ text "Read aloud to people who cannot see the picture." ]
                , field "picture-width" "Width in pixels" [ type_ "number", Html.Attributes.min "16", Html.Attributes.max "4000" ] picture.width (\words -> Typed (Picture { picture | width = words }))
                , p [ class "hint" ] [ text "Leave this empty for the picture's own size." ]
                , buttons "Apply"
                ]

        Note ->
            div [ class "popover", onEscape ]
                (List.map
                    (\( name, words, atEnd ) -> button [ type_ "button", id name, class "menu-item", onClick (Chose (InsertNote { atEnd = atEnd })) ] [ text words ])
                    [ ( "note-foot", "Footnote", False ), ( "note-end", "Endnote", True ) ]
                )


choice : ( String, String, Command ) -> Html Msg
choice ( name, words, command ) =
    button [ type_ "button", id name, class "menu-item", onClick (Chose (Table command)) ] [ text words ]


field : String -> String -> List (Html.Attribute Msg) -> String -> (String -> Msg) -> Html Msg
field name words more now typed =
    div [ class "menu-field" ]
        [ label [ for name ] [ text words ]
        , input ([ id name, value now, onInput typed ] ++ more) []
        ]


buttons : String -> Html Msg
buttons words =
    div [ class "row-end" ]
        [ button [ type_ "button", class "quiet", onClick Closed ] [ text "Cancel" ]
        , button [ type_ "submit", class "primary" ] [ text words ]
        ]
