module Editor.Proposals exposing (Msg(..), view)

{-| Suggestions in the side panel, above the comments. Other people wrote them,
so they are only ever shown as text.
-}

import Decide exposing (Verdict(..))
import Editor.Remarks as Remarks
import Html exposing (Html, article, button, dd, div, dl, dt, footer, h3, header, ol, p, section, span, text)
import Html.Attributes exposing (attribute, class, classList, id, type_)
import Html.Events exposing (onClick)
import Icon
import Peers
import Suggestions exposing (Suggestion)
import When


{-| `Settled` without a name is about every suggestion.
-}
type Msg
    = Settled Verdict (Maybe String)
    | Chose String
    | Said Remarks.Msg


view : { suggestions : List Suggestion, canDecide : Bool } -> Remarks.Context -> Remarks.Model -> Html Msg
view { suggestions, canDecide } context model =
    if List.isEmpty suggestions then
        text ""

    else
        section [ class "proposals", attribute "aria-label" "Suggestions" ]
            [ h3 [] [ text (counted (List.length suggestions)) ]
            , if canDecide && List.length suggestions > 1 then
                div [ class "row all" ]
                    [ button [ type_ "button", class "secondary", onClick (Settled Accepted Nothing) ] [ text "Accept all" ]
                    , button [ type_ "button", class "secondary", onClick (Settled Rejected Nothing) ] [ text "Reject all" ]
                    ]

              else
                text ""
            , div [] (List.map (card canDecide context model) suggestions)
            ]


counted : Int -> String
counted number =
    if number == 1 then
        "1 suggestion"

    else
        String.fromInt number ++ " suggestions"


card : Bool -> Remarks.Context -> Remarks.Model -> Suggestion -> Html Msg
card canDecide context model suggestion =
    let
        person =
            context.person suggestion.site

        change ( label, words ) =
            div [ class ("change " ++ String.toLower label) ] [ dt [] [ text label ], dd [] [ text (shown words) ] ]

        settle verdict icon label =
            button [ type_ "button", class "secondary", onClick (Settled verdict (Just suggestion.id)) ] [ Icon.view icon, text label ]
    in
    article
        [ class ("thread proposal peer-" ++ String.fromInt (Peers.colour person))
        , classList [ ( "active", model.active == Just suggestion.id ) ]
        , id ("thread-" ++ suggestion.id)
        , attribute "aria-label" ("Suggestion by " ++ person.display)
        ]
        [ header []
            [ span [ class "who" ] [ text person.display ]
            , if suggestion.at == 0 then
                text ""

              else
                span [ class "when" ] [ text (When.ago context.clock suggestion.at) ]
            ]
        , dl [] (List.map change (Suggestions.summary suggestion))
        , button [ type_ "button", class "quiet", onClick (Chose suggestion.id) ] [ text "Show in the text" ]
        , if List.isEmpty suggestion.replies then
            text ""

          else
            Html.map Said (ol [ class "messages" ] (List.map (Remarks.viewMessage context model) suggestion.replies))
        , if context.canComment then
            footer []
                [ Html.map Said (Remarks.replyForm model (Suggestions.path suggestion.id))
                , div [ class "row" ]
                    ((if canDecide then
                        [ settle Accepted "check" "Accept", settle Rejected "close" "Reject" ]

                      else
                        []
                     )
                        ++ (if not canDecide && context.mine suggestion.site then
                                [ settle Withdrawn "close" "Withdraw" ]

                            else
                                []
                           )
                    )
                ]

          else
            p [ class "hidden" ] [ text "Only editors can accept or reject this." ]
        ]


{-| Line breaks would not show, and long text would fill the panel.
-}
shown : String -> String
shown words =
    let
        line =
            String.replace "\n" "¶" words
    in
    if String.length line > 160 then
        String.left 160 line ++ "…"

    else if String.trim line == "" then
        "“" ++ line ++ "”"

    else
        line
