module Dataline.Worker.Core.ErrorTracking

open System
open System.Text.RegularExpressions
open Dataline.Worker.Core.Json

type Destination = { Endpoint: string; Key: string }

type Origin =
    | Request of method: string * route: string
    | Scheduled of expression: string
    | Background of operation: string
    | Router of operation: string

type Failure =
    { Name: string
      Message: string
      Stack: string option }

let library = "dataline-worker"

let private maxMessage = 300
let private maxFrames = 40

let destination (host: string option) (key: string option) : Destination option =
    let host = (defaultArg host "").Trim().TrimEnd('/')
    let key = (defaultArg key "").Trim()

    if key = "" || not (host.StartsWith "https://" || host.StartsWith "http://") then
        None
    else
        Some { Endpoint = $"{host}/i/v0/e/"; Key = key }

type NativeError =
    private
        { Code: string
          Build: string
          Name: string
          Message: string }

let parseNativeError body =
    match parse body with
    | Some(JObject fields as json) when fields.Length = 3 ->
        match field "code" json, field "platform" json, field "build" json with
        | JString code, JString "macos", JString build when build.Length <= 32 && Regex.IsMatch(build, @"^[0-9]+(\.[0-9]+){0,2}(?![\s\S])") ->
            let error name message = Some { Code = code; Build = build; Name = name; Message = message }

            match code with
            | "outbox_read" -> error "DatalineOutboxReadError" "Could not read a queued call report."
            | "outbox_decode" -> error "DatalineOutboxDecodeError" "Could not decode a queued call report."
            | "outbox_write" -> error "DatalineOutboxWriteError" "Could not save a queued call report."
            | _ -> None
        | _ -> None
    | _ -> None

let nativeBody (destination: Destination) timestamp (error: NativeError) =
    let thrown =
        JObject
            [ "type", JString error.Name
              "value", JString error.Message
              "mechanism", JObject [ "type", JString "native"; "handled", JBool true; "synthetic", JBool true ] ]

    JObject
        [ "api_key", JString destination.Key
          "event", JString "$exception"
          "distinct_id", JString "dataline-native"
          "timestamp", JString timestamp
          "properties",
          JObject
              [ "$exception_list", JArray [ thrown ]
                "$exception_level", JString "error"
                "$process_person_profile", JBool false
                "$geoip_disable", JBool true
                "$lib", JString library
                "native", JBool true
                "code", JString error.Code
                "platform", JString "macos"
                "build", JString error.Build ] ]
    |> serialize

let private redactions =
    [ @"\{[\s\S]*\}|\[\s*[\{\[""][\s\S]*", "[data]"
      @"[A-Za-z][A-Za-z0-9+.-]*://[^\s'""<>]+", "[url]"
      @"/(join|calls)/[^\s'""<>]+", "/$1/[redacted]"
      @"\b(Bearer|Basic)\s+\S+", "$1 [redacted]"
      @"\b\d{1,3}(\.\d{1,3}){3}\b", "[address]"
      @"\b([0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}\b", "[address]"
      @"\b[A-Za-z0-9_-]{16,}\b", "[redacted]" ]

let scrub (message: string) =
    let cleaned =
        redactions
        |> List.fold (fun current (pattern, replacement) -> Regex.Replace(current, pattern, replacement)) message

    if cleaned.Length > maxMessage then cleaned.Substring(0, maxMessage) else cleaned

let private frame (line: string) =
    let m = Regex.Match(line.Trim(), @"^at (?:(.+?) \()?([^()]+?):(\d+):(\d+)\)?$")

    if not m.Success then
        None
    else
        let file = m.Groups.[2].Value.Split('/') |> Array.last
        let name = if m.Groups.[1].Success then m.Groups.[1].Value else "<anonymous>"

        Some(
            JObject
                [ "platform", JString "node:javascript"
                  "function", JString name
                  "filename", JString file
                  "lineno", JNumber(float m.Groups.[3].Value)
                  "colno", JNumber(float m.Groups.[4].Value)
                  "in_app", JBool true ]
        )

let body
    (destination: Destination)
    (timestamp: string)
    (release: string option)
    (origin: Origin)
    (failure: Failure)
    : string =
    let handler, transaction, handled, synthetic =
        match origin with
        | Request(method, route) -> "fetch", $"{method} {route}", false, false
        | Scheduled expression -> "scheduled", $"cron {expression}", false, true
        | Background operation -> "background", operation, false, true
        | Router operation -> "router", operation, true, true

    let frames =
        match failure.Stack with
        | Some stack -> stack.Split '\n' |> Array.choose frame |> Array.truncate maxFrames |> Array.rev |> List.ofArray
        | None -> []

    let thrown =
        [ "type", JString(scrub failure.Name)
          "value", JString(scrub failure.Message)
          "mechanism", JObject [ "type", JString handler; "handled", JBool handled; "synthetic", JBool synthetic ] ]
        @ (if frames.IsEmpty then
               []
           else
               [ "stacktrace", JObject [ "type", JString "raw"; "frames", JArray frames ] ])

    JObject
        [ "api_key", JString destination.Key
          "event", JString "$exception"
          "distinct_id", JString library
          "timestamp", JString timestamp
          "properties",
          JObject(
              [ "$exception_list", JArray [ JObject thrown ]
                "$exception_level", JString "error"
                "$process_person_profile", JBool false
                "$lib", JString library
                "environment", JString "production"
                "handler", JString handler
                "transaction", JString transaction ]
              @ (release |> Option.map (fun id -> "release", JString id) |> Option.toList)
          ) ]
    |> serialize
