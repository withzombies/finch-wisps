module Session exposing (Session, Status(..), content, disconnected, init, opened, received, typed)

{-| An editing session, apart from how it is drawn or connected. Each function
returns the messages to send.
-}

import Dict exposing (Dict)
import Protocol exposing (ClientMessage(..), Identity, ServerMessage(..))
import Text exposing (Operation, Text)


type Status
    = Connecting
    | Live
    | Offline
    | Stopped String


{-| `screens` remembers the document behind each revision the text box may still
be showing. `unconfirmed` holds our own edits until the server reports them.
-}
type alias Session =
    { status : Status
    , identity : Maybe Identity
    , doc : Text
    , revision : Int
    , screens : Dict Int Text
    , unconfirmed : List Operation
    }


init : Session
init =
    { status = Connecting
    , identity = Nothing
    , doc = Text.empty
    , revision = 0
    , screens = Dict.singleton 0 Text.empty
    , unconfirmed = []
    }


content : Session -> { revision : Int, text : String }
content session =
    { revision = session.revision, text = Text.toString session.doc }


opened : Session -> ( Session, List ClientMessage )
opened session =
    case session.status of
        Stopped _ ->
            ( session, [] )

        _ ->
            ( session, [ Hello session.identity (Text.version session.doc) ] )


disconnected : Session -> Session
disconnected session =
    case session.status of
        Stopped _ ->
            session

        _ ->
            { session | status = Offline }


received : ServerMessage -> Session -> ( Session, List ClientMessage )
received message session =
    case message of
        Welcome identity version operations ->
            let
                unsent =
                    List.filter (\op -> op.seq > Maybe.withDefault 0 (Dict.get identity.site version)) session.unconfirmed

                next =
                    merge operations { session | status = Live, identity = Just identity, unconfirmed = unsent }
            in
            ( next
            , if List.isEmpty unsent then
                []

              else
                [ Edit unsent ]
            )

        Edited operations ->
            ( merge operations session, [] )

        Refused reason ->
            ( { session | status = Stopped reason }, [] )


merge : List Operation -> Session -> Session
merge operations session =
    let
        doc =
            Text.apply operations session.doc
    in
    if Text.toString doc == Text.toString session.doc then
        { session | doc = doc, screens = Dict.insert session.revision doc session.screens }

    else
        draw { session | doc = doc }


draw : Session -> Session
draw session =
    let
        revision =
            session.revision + 1
    in
    { session | revision = revision, screens = Dict.insert revision session.doc session.screens }


{-| The user changed the text box while it showed `revision`. Work out the edit
against that screen, then merge it like anyone else's, so an edit that arrived
but was not drawn yet is never mistaken for something the user deleted.
-}
typed : Int -> String -> Session -> ( Session, List ClientMessage )
typed revision text session =
    case ( session.identity, Dict.get revision session.screens ) of
        ( Just identity, Just screen ) ->
            let
                ( edited, operations ) =
                    Text.edit identity.site text screen

                doc =
                    Text.apply operations session.doc

                next =
                    { session
                        | doc = doc
                        , unconfirmed = session.unconfirmed ++ operations
                        , screens =
                            session.screens
                                |> Dict.filter (\shown _ -> shown >= revision)
                                |> Dict.map
                                    (\shown other ->
                                        if shown == revision then
                                            edited

                                        else
                                            Text.apply operations other
                                    )
                    }
            in
            ( if revision < session.revision then
                draw next

              else
                next
            , if List.isEmpty operations || session.status /= Live then
                []

              else
                [ Edit operations ]
            )

        _ ->
            ( session, [] )
