module Rich exposing (Action(..), Command(..), Edit, Pasted, chosen, indentedBy, perform, setParagraph)

{-| What each editing command means, as operations on the document. Every
function works on the document the person was looking at.

Positions count Unicode scalars. A paragraph's own attributes sit on the line
break that ends it, or on the end of the document for the last one, so commands
that add or remove line breaks have to decide which paragraph keeps its look.
Tables.perform comes before this and deals with whatever touches a table.

-}

import Dict exposing (Dict)
import Look exposing (Look, Range, attributesAt, inlineOnly, linkAround, look, paragraphAt, selected)
import Operation exposing (Operation, scalars)
import Style exposing (Attributes)
import Text exposing (Text)


type alias Pasted =
    { runs : List { text : String, attributes : Attributes }, ending : Attributes }


type Action
    = Insert String
    | Paste Pasted
    | Split
    | Remove
    | Backspace
    | RemoveForward
    | Toggle String
    | Set String (Maybe String)
    | ToggleBlock String
    | SetBlock String (Maybe String)
    | Indent Int
    | SetLink (Maybe String)
    | SetPicture { alt : Maybe String, width : Maybe String }
    | InsertTable { rows : Int, columns : Int }
    | Table Command
    | FillCell String
    | Drop Pasted
    | InsertNote { atEnd : Bool }


{-| What the table menu offers. These go by the cells that are selected.
`NextRow` is Tab in the last cell, which goes on to the start of a new row.
-}
type Command
    = RowAbove
    | RowBelow
    | ColumnLeft
    | ColumnRight
    | DeleteRows
    | DeleteColumns
    | DeleteTable
    | HeaderRow
    | NextRow


{-| The document afterwards and what should be selected in it.
-}
type alias Edit =
    { doc : Text, operations : List Operation, selection : Maybe Range }


perform : String -> Dict String (Maybe String) -> Range -> Action -> Text -> Edit
perform site typing range action doc =
    case action of
        Insert text ->
            insert site typing range text doc

        Paste pasted ->
            paste site range pasted doc

        Split ->
            splitParagraph site range doc

        Remove ->
            remove site range doc

        Backspace ->
            backspace site range doc

        RemoveForward ->
            remove site range doc

        Toggle name ->
            let
                value =
                    if Dict.member name (look range (Text.drawing doc)).inline then
                        Nothing

                    else
                        Just "on"
            in
            setInline site range name value doc

        Set name value ->
            setInline site range name value doc

        ToggleBlock value ->
            let
                all =
                    List.all (\each -> Dict.get "block" each.attributes == Just value) (selected range (Text.drawing doc))
            in
            setBlock site
                range
                "block"
                (if all then
                    Nothing

                 else
                    Just value
                )
                doc

        SetBlock name value ->
            setBlock site range name value doc

        Indent by ->
            indent site range by doc

        SetLink address ->
            setLink site range address doc

        SetPicture { alt, width } ->
            let
                described =
                    setInline site range "alt" alt doc

                sized =
                    setInline site range "width" width described.doc
            in
            { sized | operations = described.operations ++ sized.operations }

        -- The rest is up to Tables.
        _ ->
            { doc = doc, operations = [], selection = Nothing }


collapsed : Int -> Maybe Range
collapsed position =
    Just { from = position, to = position }


insert : String -> Dict String (Maybe String) -> Range -> String -> Text -> Edit
insert site typing range text doc =
    let
        size =
            scalars text

        shorter =
            remove site range doc

        ( typed, typing_ ) =
            Text.splice site { position = range.from, removed = 0, inserted = text } shorter.doc

        operations =
            shorter.operations ++ typing_

        -- Typing over a selection, or before the first character of a
        -- paragraph, takes the look of the character that is there. Anywhere
        -- else the marks themselves decide, as they do on every replica.
        borrowed =
            if range.to > range.from || (startsParagraph range.from doc && not (List.member (Text.slice range.from 1 doc) [ "", "\n" ])) then
                Just (Dict.filter (\name _ -> Style.grows name) (attributesAt range.from (Text.drawing doc)))

            else
                Nothing

        breaks =
            String.contains "\n" text

        ( styled, more ) =
            if borrowed == Nothing && Dict.isEmpty typing && not breaks then
                ( typed, [] )

            else
                let
                    paragraph =
                        paragraphAt range.from (Text.drawing shorter.doc)

                    natural =
                        attributesAt range.from (Text.drawing typed)

                    look_ =
                        Dict.foldl (\name value -> Dict.update name (always value)) (Maybe.withDefault natural borrowed) typing
                in
                Style.match site
                    (List.filter Style.grows Style.inlineNames ++ Style.paragraphNames)
                    { wanted = [ { position = range.from, size = size, attributes = Dict.union (inlineOnly look_) paragraph.attributes } ]
                    , ending = Nothing
                    }
                    typed
    in
    { doc = styled, operations = operations ++ more, selection = collapsed (range.from + size) }


startsParagraph : Int -> Text -> Bool
startsParagraph position doc =
    position == 0 || Text.slice (position - 1) 1 doc == "\n"


remove : String -> Range -> Text -> Edit
remove site range doc =
    if range.to <= range.from then
        { doc = doc, operations = [], selection = collapsed range.from }

    else
        let
            ( shorter, operations ) =
                Text.splice site { position = range.from, removed = range.to - range.from, inserted = "" } doc

            -- Joining two paragraphs keeps the look of the first, unless
            -- nothing of the first is left.
            ( done, more ) =
                if String.contains "\n" (Text.slice range.from (range.to - range.from) doc) then
                    let
                        drawing =
                            Text.drawing doc

                        first =
                            paragraphAt range.from drawing

                        last =
                            paragraphAt range.to drawing
                    in
                    if range.from > first.start then
                        setParagraph site (range.from + last.end - range.to) first.attributes shorter

                    else
                        ( shorter, [] )

                else
                    ( shorter, [] )
        in
        { doc = done, operations = operations ++ more, selection = collapsed range.from }


{-| Give the paragraph ending at `end` these attributes and no others.
-}
setParagraph : String -> Int -> Attributes -> Text -> ( Text, List Operation )
setParagraph site end attributes doc =
    if end >= (Text.drawing doc).size then
        Style.match site Style.paragraphNames { wanted = [], ending = Just attributes } doc

    else
        Style.match site Style.paragraphNames { wanted = [ { position = end, size = 1, attributes = attributes } ], ending = Nothing } doc


{-| With only a caret at the start of a paragraph, undo its indent, then its
style, and only then join it to the one before.
-}
backspace : String -> Range -> Text -> Edit
backspace site range doc =
    let
        paragraph =
            paragraphAt range.to (Text.drawing doc)

        plain =
            outdented paragraph.attributes
    in
    if startsParagraph range.to doc && plain /= paragraph.attributes then
        let
            ( done, operations ) =
                setParagraph site paragraph.end plain doc
        in
        { doc = done, operations = operations, selection = collapsed range.to }

    else
        remove site range doc


outdented : Attributes -> Attributes
outdented attributes =
    if Dict.member "indent" attributes then
        indentedBy -1 attributes

    else
        Dict.remove "block" attributes


indentedBy : Int -> Attributes -> Attributes
indentedBy by attributes =
    let
        level =
            Dict.get "indent" attributes |> Maybe.andThen String.toInt |> Maybe.withDefault 0 |> (+) by |> clamp 0 8
    in
    if level == 0 then
        Dict.remove "indent" attributes

    else
        Dict.insert "indent" (String.fromInt level) attributes


splitParagraph : String -> Range -> Text -> Edit
splitParagraph site range before =
    let
        shorter =
            remove site range before

        paragraph =
            paragraphAt range.from (Text.drawing shorter.doc)

        plain =
            outdented paragraph.attributes

        isHeading =
            List.member (Dict.get "block" paragraph.attributes) [ Just "h1", Just "h2", Just "h3" ]

        normal =
            Dict.remove "block" paragraph.attributes

        ( first, second ) =
            if isHeading && range.from == paragraph.end then
                ( paragraph.attributes, normal )

            else if isHeading && range.from == paragraph.start then
                ( normal, paragraph.attributes )

            else
                ( paragraph.attributes, paragraph.attributes )
    in
    if paragraph.start == paragraph.end && plain /= paragraph.attributes then
        -- Enter in an empty list item leaves the list.
        let
            ( done, more ) =
                setParagraph site paragraph.end plain shorter.doc
        in
        { doc = done, operations = shorter.operations ++ more, selection = collapsed range.from }

    else
        let
            ( longer, breaking ) =
                Text.splice site { position = range.from, removed = 0, inserted = "\n" } shorter.doc

            ( ended, styleFirst ) =
                setParagraph site range.from first longer

            ( done, styleSecond ) =
                setParagraph site (paragraph.end + 1) second ended
        in
        { doc = done
        , operations = shorter.operations ++ breaking ++ styleFirst ++ styleSecond
        , selection = collapsed (range.from + 1)
        }


paste : String -> Range -> Pasted -> Text -> Edit
paste site range pasted doc =
    let
        target =
            paragraphAt range.from (Text.drawing doc)

        last =
            paragraphAt range.to (Text.drawing doc)

        shorter =
            remove site range doc

        ( longer, inserting ) =
            Text.splice site
                { position = range.from, removed = 0, inserted = String.concat (List.map .text pasted.runs) }
                (if List.any (.attributes >> Dict.member "cell") pasted.runs then
                    Text.leap shorter.doc

                 else
                    shorter.doc
                )

        -- In a cell, every paragraph stays in that cell.
        cell =
            Dict.filter (\name _ -> name == "cell" || name == "head") target.attributes

        kept attributes =
            if Dict.isEmpty cell then
                Style.clean attributes

            else
                Dict.union cell (Dict.remove "head" (Style.clean attributes))

        place run ( position, broken, wanted ) =
            let
                size =
                    scalars run.text

                isBreak =
                    String.contains "\n" run.text

                attributes =
                    -- What follows existing text joins that paragraph.
                    if isBreak && not broken && range.from > target.start then
                        target.attributes

                    else
                        kept run.attributes
            in
            ( position + size, broken || isBreak, { position = position, size = size, attributes = attributes } :: wanted )

        ( stop, _, reversed ) =
            List.foldl place ( range.from, False, [] ) pasted.runs

        ( styled, styling ) =
            Style.match site Style.everyName { wanted = List.reverse reversed, ending = Nothing } longer

        ( done, ending ) =
            if range.from == target.start && range.to == last.end && not (Dict.isEmpty pasted.ending) then
                setParagraph site stop (kept pasted.ending) styled

            else
                ( styled, [] )
    in
    { doc = done, operations = shorter.operations ++ inserting ++ styling ++ ending, selection = collapsed stop }


setInline : String -> Range -> String -> Maybe String -> Text -> Edit
setInline site range name value doc =
    let
        ( done, operations ) =
            if range.to > range.from then
                Text.format site
                    { position = range.from, count = range.to - range.from, name = name, value = value, grows = Style.grows name }
                    doc

            else
                ( doc, [] )
    in
    { doc = done, operations = operations, selection = Nothing }


setBlock : String -> Range -> String -> Maybe String -> Text -> Edit
setBlock site range name value doc =
    case selected range (Text.drawing doc) of
        first :: rest ->
            let
                last =
                    List.foldl always first rest

                ( done, operations ) =
                    Text.format site
                        { position = first.end, count = last.end - first.end + 1, name = name, value = value, grows = False }
                        doc
            in
            { doc = done, operations = operations, selection = Nothing }

        [] ->
            { doc = doc, operations = [], selection = Nothing }


indent : String -> Range -> Int -> Text -> Edit
indent site range by doc =
    let
        shift paragraph ( current, operations ) =
            setParagraph site paragraph.end (indentedBy by paragraph.attributes) current
                |> Tuple.mapSecond (\more -> operations ++ more)

        ( done, all ) =
            List.foldl shift ( doc, [] ) (selected range (Text.drawing doc))
    in
    { doc = done, operations = all, selection = Nothing }


{-| Link the selection. With only a caret, change the link around it, or insert
the address itself when there is none.
-}
setLink : String -> Range -> Maybe String -> Text -> Edit
setLink site range address doc =
    if range.to > range.from then
        setInline site range "link" address doc

    else
        case ( linkAround range.from (Text.drawing doc), address ) of
            ( Just around, _ ) ->
                setInline site around "link" address doc

            ( Nothing, Just new ) ->
                paste site range { runs = [ { text = new, attributes = Dict.singleton "link" new } ], ending = Dict.empty } doc

            ( Nothing, Nothing ) ->
                { doc = doc, operations = [], selection = Nothing }


{-| With only a caret, inline formatting is a choice for the next characters.
-}
chosen : Look -> Action -> Maybe ( String, Maybe String )
chosen current action =
    case action of
        Toggle name ->
            Just
                ( name
                , if Dict.member name current.inline then
                    Nothing

                  else
                    Just "on"
                )

        Set name value ->
            if Style.grows name then
                Just ( name, value )

            else
                Nothing

        _ ->
            Nothing
