module Dataline.Worker.Core.Contact

open Dataline.Worker.Core.Time

type History =
    { LinkedAt: Instant
      RevokedAt: Instant option
      CheckedInAt: Instant option
      ReportReceivedAt: Instant option }

let quietDays = 3
let private quietAfter = float quietDays * 86400.0
let explanation = "Sharing may be paused, or the Mac may be asleep or offline."

let latest (history: History) =
    [ history.CheckedInAt; history.ReportReceivedAt ]
    |> List.choose id
    |> List.fold max history.LinkedAt

let isQuiet (now: Instant) (history: History) =
    history.RevokedAt.IsNone && now - latest history > quietAfter
