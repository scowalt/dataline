module Dataline.Worker.Core.Routing

open System.Text.RegularExpressions

type OwnerPage =
    | Overview
    | CallPage of id: string
    | Devices

type OwnerAction =
    | CreateLink
    | RevokeDevice
    | DeleteDevice

type DeviceCommand =
    | EndSharing
    | PutCall of id: string
    | CheckIn
    | NativeError

type Route =
    | Health
    | Owner of OwnerPage
    | OwnerDoes of OwnerAction
    | Join of code: string
    | RedeemLink
    | Device of DeviceCommand
    | MethodNotAllowed of allowed: string
    | NotFound

let private uuid = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"

let isCode (code: string) =
    Regex.IsMatch(code, "^[A-Za-z0-9_-]{16,64}$")

let private captured (pattern: string) (path: string) =
    let m = Regex.Match(path, pattern)
    if m.Success then Some m.Groups.[1].Value else None

let private reading (verb: string) (route: Route) =
    match verb with
    | "GET"
    | "HEAD" -> route
    | _ -> MethodNotAllowed "GET, HEAD"

let private only (allowed: string) (verb: string) (route: Route) =
    if verb = allowed then route else MethodNotAllowed allowed

let route (verb: string) (path: string) =
    match path with
    | "/health" -> reading verb Health
    | "/" -> reading verb (Owner Overview)
    | "/links" ->
        match verb with
        | "POST" -> OwnerDoes CreateLink
        | "GET"
        | "HEAD" -> Owner Devices
        | _ -> MethodNotAllowed "GET, HEAD, POST"
    | "/links/revoke" -> only "POST" verb (OwnerDoes RevokeDevice)
    | "/links/delete" -> only "POST" verb (OwnerDoes DeleteDevice)
    | "/v1/link" -> only "POST" verb RedeemLink
    | "/v1/device" -> only "DELETE" verb (Device EndSharing)
    | "/v1/checkin" -> only "POST" verb (Device CheckIn)
    | "/v1/native-errors" -> only "POST" verb (Device NativeError)
    | _ ->
        match captured $"^/calls/({uuid})$" path with
        | Some id -> reading verb (Owner(CallPage(id.ToLowerInvariant())))
        | None ->
            match captured $"^/v1/calls/({uuid})$" path with
            | Some id -> only "PUT" verb (Device(PutCall(id.ToLowerInvariant())))
            | None ->
                match captured "^/join/([^/]+)/?$" path with
                | Some code -> reading verb (Join code)
                | None -> NotFound

let template (route: Route) =
    match route with
    | Health -> "/health"
    | Owner Overview -> "/"
    | Owner(CallPage _) -> "/calls/{id}"
    | Owner Devices
    | OwnerDoes CreateLink -> "/links"
    | OwnerDoes RevokeDevice -> "/links/revoke"
    | OwnerDoes DeleteDevice -> "/links/delete"
    | Join _ -> "/join/{code}"
    | RedeemLink -> "/v1/link"
    | Device EndSharing -> "/v1/device"
    | Device(PutCall _) -> "/v1/calls/{id}"
    | Device CheckIn -> "/v1/checkin"
    | Device NativeError -> "/v1/native-errors"
    | MethodNotAllowed _
    | NotFound -> "other"
