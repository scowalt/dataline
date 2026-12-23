module Dataline.Worker.Core.Time

open System
open System.Text.RegularExpressions

type Instant = float

type LocalTime =
    { Year: int
      Month: int
      Day: int
      Hour: int
      Minute: int
      Second: int }

type Clock = string -> Instant -> LocalTime option

let private epoch = DateTime(1970, 1, 1)

let private stamped =
    @"^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(Z|[+-]\d{2}:\d{2})$"

let private earliest = (DateTime(2000, 1, 1) - epoch).TotalSeconds
let private afterLatest = (DateTime(2101, 1, 1) - epoch).TotalSeconds

let parse (stamp: string) : Instant option =
    let m = Regex.Match(stamp, stamped)

    if not m.Success then
        None
    else
        let part (i: int) = int m.Groups.[i].Value
        let zone = m.Groups.[7].Value

        let offsetMinutes =
            if zone = "Z" then
                0
            else
                (if zone.[0] = '-' then -1 else 1)
                * (int (zone.Substring(1, 2)) * 60 + int (zone.Substring(4, 2)))

        let valid =
            part 1 >= 1999
            && part 1 <= 2101
            && part 2 >= 1
            && part 2 <= 12
            && part 3 >= 1
            && part 3 <= DateTime.DaysInMonth(part 1, part 2)
            && part 4 <= 23
            && part 5 <= 59
            && part 6 <= 59
            && abs offsetMinutes <= 18 * 60

        if not valid then
            None
        else
            let wall = DateTime(part 1, part 2, part 3, part 4, part 5, part 6)
            let instant = (wall - epoch).TotalSeconds - float (offsetMinutes * 60)

            if instant >= earliest && instant < afterLatest then
                Some instant
            else
                None

let private utcParts (instant: Instant) : LocalTime =
    let moment = epoch.AddSeconds(floor instant)

    { Year = moment.Year
      Month = moment.Month
      Day = moment.Day
      Hour = moment.Hour
      Minute = moment.Minute
      Second = moment.Second }

let private pad (width: int) (value: int) = (string value).PadLeft(width, '0')

let iso (instant: Instant) =
    let t = utcParts instant
    $"{pad 4 t.Year}-{pad 2 t.Month}-{pad 2 t.Day}T{pad 2 t.Hour}:{pad 2 t.Minute}:{pad 2 t.Second}Z"

type Zoned =
    { At: Instant -> LocalTime
      Name: string }

let zoned (clock: Clock) (timeZone: string) (reference: Instant) : Zoned =
    match clock timeZone reference with
    | Some _ ->
        let place =
            (timeZone.Split '/' |> Array.last).Replace("_", " ")

        { At = fun instant -> clock timeZone instant |> Option.defaultWith (fun () -> utcParts instant)
          Name = if timeZone.Contains "/" && not (timeZone.StartsWith "Etc/") then $"{place} time" else timeZone }
    | None -> { At = utcParts; Name = "UTC" }

let private months =
    [| "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct"; "Nov"; "Dec" |]

let private weekdays = [| "Sun"; "Mon"; "Tue"; "Wed"; "Thu"; "Fri"; "Sat" |]

let monthDay (t: LocalTime) = $"{months.[t.Month - 1]} {t.Day}"

let weekdayDate (t: LocalTime) =
    let weekday = int (DateTime(t.Year, t.Month, t.Day).DayOfWeek)
    $"{weekdays.[weekday]} {monthDay t}"

let private twelveHour (hour: int) =
    match hour % 12 with
    | 0 -> 12
    | other -> other

let private meridiem (t: LocalTime) = if t.Hour < 12 then "AM" else "PM"

let clockTime (t: LocalTime) =
    $"{twelveHour t.Hour}:{pad 2 t.Minute} {meridiem t}"

let exactTime (t: LocalTime) =
    $"{twelveHour t.Hour}:{pad 2 t.Minute}:{pad 2 t.Second} {meridiem t}"

let span (first: LocalTime) (last: LocalTime) =
    let sameDay = (first.Year, first.Month, first.Day) = (last.Year, last.Month, last.Day)

    if not sameDay then
        $"{clockTime first} to {weekdayDate last}, {clockTime last}"
    elif meridiem first = meridiem last then
        $"{twelveHour first.Hour}:{pad 2 first.Minute} to {clockTime last}"
    else
        $"{clockTime first} to {clockTime last}"

let duration (seconds: float) =
    let total = int (max 0.0 (min seconds 1.0e9))

    if total < 60 then
        $"{total} s"
    elif total < 3600 then
        $"{total / 60} min {total % 60} s"
    else
        $"{total / 3600} h {total % 3600 / 60} min"

let private plural (count: int) (unit: string) =
    if count = 1 then $"1 {unit}" else $"{count} {unit}s"

let ago (now: Instant) (instant: Instant) =
    let seconds = max 0.0 (now - instant)

    if seconds < 3600.0 then
        "less than an hour ago"
    elif seconds < 86400.0 then
        $"""{plural (int (seconds / 3600.0)) "hour"} ago"""
    else
        $"""{plural (int (seconds / 86400.0)) "day"} ago"""

let until (now: Instant) (instant: Instant) =
    let days = int (ceil (max 0.0 (instant - now) / 86400.0))
    $"""in {plural days "day"}"""
