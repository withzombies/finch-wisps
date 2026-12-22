module Notice exposing (demoted, lost, nowYouCan, offlineLost, offlineSettled, or, settled, unheard, waiting)

{-| What an editing session tells the person about their access and their work.
-}

import Access exposing (Role(..))


{-| Edits made after access was lost, before this server had heard of it.
-}
lost : String
lost =
    "Your access to this document changed before this page heard of it. What you wrote since then was not kept."


demoted : String
demoted =
    "Your access changed, so your last edit was not saved."


offlineLost : String
offlineLost =
    "your access changed while you were offline, so your latest edits could not be saved"


{-| A suggestion was accepted while its author was still changing it.
-}
settled : String
settled =
    "That text had just been accepted or changed, so your last edit was not saved."


offlineSettled : String
offlineSettled =
    "a suggestion you changed offline had been accepted, so your latest edits could not be saved"


waiting : String
waiting =
    "Your latest edits build on text that has not reached this server yet. They will be saved when it arrives."


{-| A server that joined lately, or was cut off, lacks what the others know.
-}
unheard : String
unheard =
    "This server does not know this document or your sign-in yet. Your work is safe in this browser, and it will go on trying."


nowYouCan : Role -> String
nowYouCan role =
    case role of
        Viewer ->
            "You can now only read this document."

        Commenter ->
            "You can now comment and suggest changes, but not edit."

        _ ->
            "You can now edit this document."


{-| The server's words, or what was there before if it has none.
-}
or : Maybe String -> String -> Maybe String
or before words =
    if words == "" then
        before

    else
        Just words
