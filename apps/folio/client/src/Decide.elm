module Decide exposing (Verdict(..), decide, preview)

{-| Accepting and rejecting suggestions, as ordinary edits.

Accepting works from what the person deciding could see. Words that the author
was adding at that moment stay a suggestion, because each mark names the
characters it accepts.

-}

import Claims exposing (Kind(..), Shown, kindOf, markName, shown)
import Content
import Dict
import Grid
import Look
import Operation exposing (Edge(..), Operation, advance)
import Rich exposing (Action(..))
import Set
import Style
import Tables
import Text exposing (Drawing, Text)


type Verdict
    = Accepted
    | Rejected
    | Withdrawn


verdictName : Verdict -> String
verdictName verdict =
    case verdict of
        Accepted ->
            "accepted"

        Rejected ->
            "rejected"

        Withdrawn ->
            "withdrawn"


type alias Work =
    ( Text, List Operation )


{-| Settle every suggestion that `chosen` picks. The record it leaves is only
for the list of activity.
-}
decide : String -> Verdict -> (String -> Bool) -> Text -> Work
decide site verdict chosen doc =
    let
        board =
            Claims.read (Text.marks doc)

        parts =
            shown board (Text.drawing doc)

        about kind proposals =
            Dict.toList proposals
                |> List.filterMap
                    (\( name, value ) ->
                        case kindOf name of
                            Just ( found, suggestion ) ->
                                if found == kind && chosen suggestion then
                                    Just ( suggestion, value )

                                else
                                    Nothing

                            Nothing ->
                                Nothing
                    )

        having kind =
            List.concatMap (\part -> List.map (\( suggestion, value ) -> { part = part, suggestion = suggestion, value = value }) (about kind part.proposals)) parts

        names =
            (List.concatMap (\kind -> List.map .suggestion (having kind)) [ Insertion, Removal, Formatting ]
                ++ List.map Tuple.first (about Formatting board.ending)
            )
                |> Set.fromList
                |> Set.toList

        clear kind =
            having kind |> List.map (\{ part, suggestion } -> ( markName kind suggestion, part )) |> clearAll site

        clearLeft (( left, _ ) as work) =
            shown (Claims.read (Text.marks left)) (Text.drawing left)
                |> List.concatMap (\part -> List.map (\( suggestion, _ ) -> ( markName Removal suggestion, part )) (about Removal part.proposals))
                |> (\found -> clearAll site found work)

        clearEnding work =
            List.foldl
                (\( suggestion, _ ) -> andThen (Text.mark site { from = End, to = End, name = markName Formatting suggestion, value = Nothing }))
                work
                (about Formatting board.ending)

        note work =
            List.foldl (\name -> andThen (Text.put site ("suggestion/" ++ name ++ "/decision") (Just (verdictName verdict)))) work names
    in
    case verdict of
        Accepted ->
            ( doc, [] )
                |> keepAll site (having Insertion)
                |> restyle site (having Formatting) (about Formatting board.ending)
                |> clear Formatting
                |> clearEnding
                |> hideAll site (having Formatting)
                |> removeAll site (List.map .part (having Removal))
                |> clearLeft
                |> note

        _ ->
            let
                -- Words that someone else wrote in a proposed cell keep it, or
                -- they would end up in the next one. Whoever takes back their
                -- own suggestion may not accept a part of it.
                ( kept, dropped ) =
                    if verdict == Withdrawn then
                        ( [], having Insertion )

                    else
                        List.partition (.part >> holdsOthers (List.map .part (having Insertion)) parts doc) (having Insertion)
            in
            ( doc, [] )
                |> clear Removal
                |> clear Formatting
                |> clearEnding
                |> andThen (Text.erase site (spansOf (List.map .part dropped)))
                |> clearAll site (List.map (\{ part, suggestion } -> ( markName Insertion suggestion, part )) kept)
                |> note


{-| How the document would look with every suggestion settled one way.
-}
preview : Verdict -> Text -> { drawing : Drawing, gone : List String }
preview verdict doc =
    if Claims.isEmpty (Claims.read (Text.marks doc)) then
        { drawing = Text.drawing doc, gone = Grid.removed doc }

    else
        decide "preview" verdict (always True) doc |> Tuple.first |> (\settled -> { drawing = Claims.annotate settled, gone = Grid.removed settled })


{-| Whether a proposed line break makes a new cell in which there is more than
what is proposed along with it.
-}
holdsOthers : List Shown -> List Shown -> Text -> Shown -> Bool
holdsOthers proposed parts doc =
    let
        dropped =
            List.map .position proposed |> Set.fromList

        cell =
            .attributes >> Dict.get "cell"

        -- Another line break in the same cell means that it was there before.
        older =
            List.filter (\part -> String.endsWith "\n" part.text && not (Set.member part.position dropped)) parts
                |> List.filterMap cell
                |> Set.fromList

        isNew part =
            cell part |> Maybe.map (\address -> not (Set.member address older)) |> Maybe.withDefault False
    in
    \part -> part.text == "\n" && isNew part && isShared proposed doc part


isShared : List Shown -> Text -> Shown -> Bool
isShared proposed doc part =
    let
        paragraph =
            Look.paragraphAt part.position (Text.drawing doc)

        inside =
            Claims.within { from = paragraph.start, to = paragraph.end } proposed |> List.map (\each -> ( each.position, each.size )) |> Dict.fromList |> Dict.values |> List.sum
    in
    inside < paragraph.end - paragraph.start


{-| Record that rows, columns or tables are gone, as their cells propose.
-}
hideAll : String -> List { a | part : Shown, value : String } -> Work -> Work
hideAll site found work =
    let
        key { part, value } =
            Maybe.map2
                (\kind { table, row, column } ->
                    Grid.recordKey table
                        (case kind of
                            "row" ->
                                row

                            "column" ->
                                column

                            _ ->
                                table
                        )
                )
                (Dict.get "gone" (Claims.changeOf value) |> Maybe.andThen identity)
                (Dict.get "cell" part.attributes |> Maybe.andThen Content.address)

        known =
            Set.fromList (Grid.removed (Tuple.first work))
    in
    Set.diff (Set.fromList (List.filterMap key found)) known
        |> Set.foldl (\each -> andThen (Text.put site each (Just "yes"))) work


andThen : (Text -> Work) -> Work -> Work
andThen make ( doc, done ) =
    make doc |> Tuple.mapSecond (\more -> done ++ more)


{-| Characters that several suggestions propose are named once.
-}
spansOf : List Shown -> List Operation.Span
spansOf parts =
    parts
        |> List.map (\part -> ( ( part.start.site, part.start.counter ), { start = part.start, length = part.size } ))
        |> Dict.fromList
        |> Dict.values


{-| Proposed text becomes ordinary text. One mark from the first character seen
to the last is enough, since later ones by that site have greater numbers.
-}
keepAll : String -> List { a | part : Shown, suggestion : String } -> Work -> Work
keepAll site found work =
    let
        widen { part, suggestion } =
            Dict.update ( suggestion, part.start.site )
                (\known ->
                    let
                        last =
                            part.start.counter + part.size - 1
                    in
                    case known of
                        Just ( low, high ) ->
                            Just ( min low part.start.counter, max high last )

                        Nothing ->
                            Just ( part.start.counter, last )
                )
    in
    List.foldl widen Dict.empty found
        |> Dict.foldl
            (\( suggestion, author ) ( low, high ) ->
                andThen
                    (Text.mark site
                        { from = Before { counter = low, site = author }
                        , to = After { counter = high, site = author }
                        , name = markName Insertion suggestion
                        , value = Nothing
                        }
                    )
            )
            work


clearAll : String -> List ( String, Shown ) -> Work -> Work
clearAll site found work =
    let
        join ( name, part ) done =
            case done of
                last :: earlier ->
                    if last.name == name && advance last.size last.start == part.start then
                        { last | size = last.size + part.size } :: earlier

                    else
                        { name = name, start = part.start, size = part.size } :: done

                [] ->
                    [ { name = name, start = part.start, size = part.size } ]
    in
    List.sortBy (\( name, part ) -> ( name, part.start.site, part.start.counter )) found
        |> List.foldl join []
        |> List.foldl
            (\{ name, start, size } ->
                andThen (Text.mark site { from = Before start, to = After (advance (size - 1) start), name = name, value = Nothing })
            )
            work


{-| Give the text its proposed look. A paragraph's look goes on its line break.
-}
restyle : String -> List { a | part : Shown, value : String } -> List ( String, String ) -> Work -> Work
restyle site found ending work =
    let
        size =
            (Text.drawing (Tuple.first work)).size

        set position count ( name, value ) =
            andThen (Text.format site { position = position, count = count, name = name, value = value, grows = Style.grows name })

        fits part ( name, _ ) =
            case name of
                "gone" ->
                    False

                "head" ->
                    part.text == "\n" && Dict.member "cell" part.attributes

                _ ->
                    if Style.isContent name then
                        Dict.member "image" part.attributes

                    else
                        List.member name Style.inlineNames || part.text == "\n"

        inline =
            List.foldl
                (\{ part, value } done ->
                    List.foldl (set part.position part.size) done (List.filter (fits part) (Dict.toList (Claims.changeOf value)))
                )
                work
                found
    in
    List.foldl
        (\( _, value ) done -> List.foldl (set size 1) done (Dict.toList (Claims.changeOf value)))
        inline
        ending


{-| Remove what was proposed for removal, last part first so that the positions
of the others hold. Joined paragraphs keep the look they would get by hand. A
line break that has come to end a cell stays, and is no longer up for removal.
-}
removeAll : String -> List Shown -> Work -> Work
removeAll site parts work =
    let
        join part done =
            case done of
                last :: earlier ->
                    if part.position <= last.to then
                        { last | to = max last.to (part.position + part.size) } :: earlier

                    else
                        { from = part.position, to = part.position + part.size } :: done

                [] ->
                    [ { from = part.position, to = part.position + part.size } ]

        remove range =
            andThen (\doc -> Tables.perform site Dict.empty range Remove doc |> (\edit -> ( edit.doc, edit.operations )))
    in
    List.foldl join [] parts |> List.foldl remove work
