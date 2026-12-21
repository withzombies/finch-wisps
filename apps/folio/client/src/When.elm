module When exposing (Clock, ago, clock, day, time)

{-| Times as people say them.
-}

import Time


{-| The time now, in milliseconds since 1970, and the reader's time zone.
-}
type alias Clock =
    { now : Int, zone : Time.Zone }


{-| "just now", "5 minutes ago", "14:05", "3 March".
-}
ago : Clock -> Int -> String
ago here at =
    let
        minutes =
            (here.now - at) // 60000
    in
    if minutes < 1 then
        "just now"

    else if minutes == 1 then
        "1 minute ago"

    else if minutes < 60 then
        String.fromInt minutes ++ " minutes ago"

    else if day here at == "Today" then
        "today, " ++ time here at

    else if day here at == "Yesterday" then
        "yesterday, " ++ time here at

    else
        day here at


time : Clock -> Int -> String
time { zone } at =
    let
        two =
            String.fromInt >> String.padLeft 2 '0'

        moment =
            Time.millisToPosix at
    in
    two (Time.toHour zone moment) ++ ":" ++ two (Time.toMinute zone moment)


day : Clock -> Int -> String
day here at =
    let
        date offset =
            parts here.zone (here.now - offset)

        that =
            parts here.zone at
    in
    if that == date 0 then
        "Today"

    else if that == date 86400000 then
        "Yesterday"

    else
        that.day
            ++ " "
            ++ that.month
            ++ (if that.year == (date 0).year then
                    ""

                else
                    " " ++ that.year
               )


parts : Time.Zone -> Int -> { day : String, month : String, year : String }
parts zone at =
    let
        moment =
            Time.millisToPosix at
    in
    { day = String.fromInt (Time.toDay zone moment)
    , month = month (Time.toMonth zone moment)
    , year = String.fromInt (Time.toYear zone moment)
    }


clock : Int -> Clock
clock now =
    { now = now, zone = Time.utc }


month : Time.Month -> String
month value =
    case value of
        Time.Jan ->
            "January"

        Time.Feb ->
            "February"

        Time.Mar ->
            "March"

        Time.Apr ->
            "April"

        Time.May ->
            "May"

        Time.Jun ->
            "June"

        Time.Jul ->
            "July"

        Time.Aug ->
            "August"

        Time.Sep ->
            "September"

        Time.Oct ->
            "October"

        Time.Nov ->
            "November"

        Time.Dec ->
            "December"
