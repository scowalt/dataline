module Dataline.Worker.Store

open Fable.Core
open Fable.Core.JsInterop
open Dataline.Worker.Platform
open Dataline.Worker.Core

let private reportRetention = 180.0 * 86400.0
let private claimLease = 60.0

let private value (option: 'a option) : objnull =
    match option with
    | Some present -> box present
    | None -> null

let private column (row: objnull) (name: string) : objnull =
    match row with
    | null -> null
    | present -> present?(name)

let private textOf (row: objnull) (name: string) =
    match column row name with
    | null -> ""
    | present -> string present

let private textOption (row: objnull) (name: string) =
    match column row name with
    | null -> None
    | present -> Some(string present)

let private numberOf (row: objnull) (name: string) : float = unbox (column row name)

let private numberOption (row: objnull) (name: string) : float option =
    match column row name with
    | null -> None
    | present -> Some(unbox present)

let private query (db: Database) (sql: string) (values: objnull array) =
    async {
        let! result = db.prepare(sql).bind(values).all () |> Async.AwaitPromise
        return result.results
    }

let private execute (db: Database) (sql: string) (values: objnull array) =
    async {
        let! result = db.prepare(sql).bind(values).run () |> Async.AwaitPromise
        return result.meta.changes
    }

let private ids (db: Database) (sql: string) (values: objnull array) =
    async {
        let! rows = query db sql values
        return [ for row in rows -> textOf row "id" ]
    }

let createLink (db: Database) (codeHash: string) (name: string) (expiresAt: float) =
    execute db "INSERT INTO links (code_hash, name, expires_at) VALUES (?1, ?2, ?3)" [| box codeHash; box name; box expiresAt |]
    |> Async.Ignore

let linkIsOpen (db: Database) (codeHash: string) (now: float) =
    async {
        let! rows = query db "SELECT 1 FROM links WHERE code_hash = ?1 AND expires_at > ?2" [| box codeHash; box now |]
        return rows.Length > 0
    }

let redeemLink (db: Database) (codeHash: string) (deviceId: string) (tokenHash: string) (now: float) =
    async {
        let! results =
            db.batch
                [| db
                       .prepare(
                           """INSERT INTO devices (id, name, token_hash, linked_at)
                              SELECT ?1, name, ?2, ?3 FROM links WHERE code_hash = ?4 AND expires_at > ?3"""
                       )
                       .bind(box deviceId, box tokenHash, box now, box codeHash)
                   db.prepare("DELETE FROM links WHERE code_hash = ?1").bind(box codeHash) |]
            |> Async.AwaitPromise

        return results.[0].meta.changes > 0
    }

let deviceFor (db: Database) (tokenHash: string) =
    async {
        let! rows = query db "SELECT id FROM devices WHERE token_hash = ?1" [| box tokenHash |]
        return rows |> Array.tryHead |> Option.map (fun row -> textOf row "id")
    }

let revoke (db: Database) (deviceId: string) (now: float) =
    execute db "UPDATE devices SET token_hash = NULL, revoked_at = ?2 WHERE id = ?1 AND revoked_at IS NULL" [| box deviceId; box now |]
    |> Async.Ignore

let checkIn (db: Database) (deviceId: string) (appVersion: string) (now: float) =
    execute db "UPDATE devices SET checked_in_at = ?2, app_version = ?3 WHERE id = ?1" [| box deviceId; box now; box appVersion |]
    |> Async.Ignore

type Saved =
    | NotTheirs
    | Stored of alertOwed: bool

let saveCall (db: Database) (deviceId: string) (callId: string) (report: Report.CallReport) (now: float) =
    async {
        let alert =
            if report.EndedAt.IsSome && not report.Incidents.IsEmpty then "owed" else "none"

        let! _ =
            execute
                db
                """INSERT INTO calls (id, device_id, started_at, ended_at, received_at, report, alert)
                   VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                   ON CONFLICT (id) DO UPDATE SET
                     started_at = excluded.started_at,
                     ended_at = excluded.ended_at,
                     report = excluded.report,
                     alert = CASE WHEN calls.alert = 'none' THEN excluded.alert ELSE calls.alert END
                   WHERE calls.device_id = excluded.device_id
                     AND (excluded.ended_at IS NOT NULL OR calls.ended_at IS NULL)"""
                [| box callId
                   box deviceId
                   box report.StartedAt
                   value report.EndedAt
                   box now
                   box (Report.serialize report)
                   box alert |]

        let! rows = query db "SELECT device_id, alert, received_at FROM calls WHERE id = ?1" [| box callId |]

        match Array.tryHead rows with
        | Some row when textOf row "device_id" = deviceId ->
            if numberOf row "received_at" < now then
                do!
                    execute
                        db
                        """UPDATE devices SET checked_in_at = ?2
                           WHERE id = ?1 AND revoked_at IS NULL AND (checked_in_at IS NULL OR checked_in_at < ?2)"""
                        [| box deviceId; box now |]
                    |> Async.Ignore

            return Stored(textOf row "alert" = "owed")
        | _ -> return NotTheirs
    }

let claimAlert (db: Database) (callId: string) (now: float) =
    async {
        let! claimed =
            ids
                db
                """UPDATE calls SET alert_claimed_at = ?2
                   WHERE id = ?1 AND alert = 'owed' AND (alert_claimed_at IS NULL OR alert_claimed_at <= ?3)
                   RETURNING id"""
                [| box callId; box now; box (now - claimLease) |]

        return not claimed.IsEmpty
    }

let releaseAlert (db: Database) (callId: string) =
    execute db "UPDATE calls SET alert_claimed_at = NULL WHERE id = ?1" [| box callId |]
    |> Async.Ignore

let alertSent (db: Database) (callId: string) =
    async {
        let! changed =
            ids db "UPDATE calls SET alert = 'sent', alert_claimed_at = NULL WHERE id = ?1 AND alert = 'owed' RETURNING id" [| box callId |]

        return not changed.IsEmpty
    }

let requestClear (db: Database) (callId: string) =
    async {
        let! changed =
            ids db "UPDATE calls SET alert = 'clearing' WHERE id = ?1 AND alert IN ('owed', 'sent') RETURNING id" [| box callId |]

        return not changed.IsEmpty
    }

let clearAgain (db: Database) (callId: string) =
    execute db "UPDATE calls SET alert = 'clearing' WHERE id = ?1" [| box callId |] |> Async.Ignore

let alertCleared (db: Database) (callId: string) =
    execute db "UPDATE calls SET alert = 'cleared' WHERE id = ?1 AND alert = 'clearing'" [| box callId |]
    |> Async.Ignore

let owedAlerts (db: Database) =
    ids db "SELECT id FROM calls WHERE alert = 'owed' ORDER BY received_at LIMIT 20" [||]

let pendingClears (db: Database) =
    ids db "SELECT id FROM calls WHERE alert = 'clearing' ORDER BY received_at LIMIT 20" [||]

let call (db: Database) (callId: string) =
    async {
        let! rows =
            query
                db
                "SELECT d.name, c.report FROM calls c JOIN devices d ON d.id = c.device_id WHERE c.id = ?1"
                [| box callId |]

        return
            rows
            |> Array.tryHead
            |> Option.map (fun row ->
                Report.parse (textOf row "report")
                |> Result.map (fun report ->
                    { ReportPage.Name = textOf row "name"
                      ReportPage.Report = report }))
    }

let private summarySql =
    """SELECT id, device_id, CASE WHEN json_valid(report) THEN json_set(
         report,
         '$.legs', json('[]'),
         '$.incidents', json((SELECT json_group_array(CASE type
                                WHEN 'object' THEN json_remove(value, '$.during', '$.after', '$.series', '$.traces')
                                ELSE json_quote(value) END)
                              FROM json_each(report, '$.incidents')))
       ) ELSE report END AS report
       FROM calls ORDER BY started_at DESC"""

let private contactColumns =
    """linked_at, revoked_at, checked_in_at,
       (SELECT MAX(received_at) FROM calls WHERE device_id = devices.id) AS report_received_at"""

let private contactOf (row: objnull) : Contact.History =
    { LinkedAt = numberOf row "linked_at"
      RevokedAt = numberOption row "revoked_at"
      CheckedInAt = numberOption row "checked_in_at"
      ReportReceivedAt = numberOption row "report_received_at" }

let contacts (db: Database) =
    async {
        let! rows = query db $"SELECT {contactColumns} FROM devices" [||]
        return Array.map contactOf rows
    }

let overview (db: Database) =
    async {
        let! devices = query db $"SELECT id, name, {contactColumns} FROM devices" [||]
        let! calls = query db summarySql [||]

        let read =
            [ for row in calls ->
                  Report.parse (textOf row "report")
                  |> Result.map (fun report ->
                      textOf row "device_id",
                      { OverviewPage.Id = textOf row "id"
                        OverviewPage.Report = report }) ]

        let unreadable =
            read
            |> List.choose (fun result ->
                match result with
                | Error path -> Some path
                | Ok _ -> None)

        let byDevice =
            read
            |> List.choose Result.toOption
            |> List.groupBy fst
            |> Map.ofList

        let views =
            [ for row in devices ->
                  let id = textOf row "id"

                  { OverviewPage.Name = textOf row "name"
                    OverviewPage.Contact = contactOf row
                    OverviewPage.Calls =
                      byDevice
                      |> Map.tryFind id
                      |> Option.defaultValue []
                      |> List.map snd } ]

        return views, unreadable
    }

let devices (db: Database) =
    async {
        let! rows =
            query
                db
                $"""SELECT id, name, {contactColumns}, app_version,
                          (SELECT COUNT(*) FROM calls WHERE device_id = devices.id) AS calls
                   FROM devices ORDER BY revoked_at IS NOT NULL, linked_at DESC"""
                [||]

        return
            [ for row in rows ->
                  { LinkPages.Id = textOf row "id"
                    LinkPages.Name = textOf row "name"
                    LinkPages.Contact = contactOf row
                    LinkPages.AppVersion = textOption row "app_version"
                    LinkPages.Calls = int (numberOf row "calls") } ]
    }

let openAlertsOf (db: Database) (deviceId: string) =
    ids db "SELECT id FROM calls WHERE device_id = ?1 AND alert IN ('sent', 'clearing')" [| box deviceId |]

let deleteDevice (db: Database) (deviceId: string) =
    db.batch
        [| db.prepare("DELETE FROM calls WHERE device_id = ?1").bind(box deviceId)
           db.prepare("DELETE FROM devices WHERE id = ?1").bind(box deviceId) |]
    |> Async.AwaitPromise
    |> Async.Ignore

let expiredOpenAlerts (db: Database) (now: float) =
    ids db "SELECT id FROM calls WHERE received_at < ?1 AND alert IN ('sent', 'clearing') LIMIT 40" [| box (now - reportRetention) |]

let deleteExpired (db: Database) (now: float) =
    db.batch
        [| db.prepare("DELETE FROM calls WHERE received_at < ?1").bind(box (now - reportRetention))
           db.prepare("DELETE FROM links WHERE expires_at <= ?1").bind(box now) |]
    |> Async.AwaitPromise
    |> Async.Ignore
