module Dataline.Worker.Platform

open System
open Fable.Core
open Dataline.Worker.Core

type Headers =
    abstract get: name: string -> string option

type Chunk =
    abstract ``done``: bool
    abstract value: obj

type Reader =
    abstract read: unit -> JS.Promise<Chunk>
    abstract cancel: unit -> JS.Promise<unit>

type BodyStream =
    abstract getReader: unit -> Reader

type Request =
    abstract url: string
    abstract method: string
    abstract headers: Headers
    abstract body: BodyStream option

type Response =
    abstract ok: bool
    abstract status: int

type Meta =
    abstract changes: int

type Result =
    abstract results: objnull array
    abstract meta: Meta

type Statement =
    abstract bind: [<ParamArray>] values: objnull array -> Statement
    abstract all: unit -> JS.Promise<Result>
    abstract run: unit -> JS.Promise<Result>

type Database =
    abstract prepare: sql: string -> Statement
    abstract batch: statements: Statement array -> JS.Promise<Result array>

type VersionMetadata =
    abstract id: string

type Context =
    abstract waitUntil: JS.Promise<unit> -> unit

type Env =
    [<Emit("$0.DB")>]
    abstract db: Database

    [<Emit("$0.CF_VERSION_METADATA")>]
    abstract versionMetadata: VersionMetadata option

    [<Emit("$0.PUBLIC_ORIGIN")>]
    abstract publicOrigin: string option

    [<Emit("$0.SHARING_WITH")>]
    abstract sharingWith: string option

    [<Emit("$0.DOWNLOAD_URL")>]
    abstract downloadUrl: string option

    [<Emit("$0.ACCESS_ISSUER")>]
    abstract accessIssuer: string option

    [<Emit("$0.ACCESS_AUD")>]
    abstract accessAudience: string option

    [<Emit("$0.ALERTS_URL")>]
    abstract alertsUrl: string option

    [<Emit("$0.ALERTS_TOKEN")>]
    abstract alertsToken: string option

    [<Emit("$0.ERROR_TRACKING_HOST")>]
    abstract errorTrackingHost: string option

    [<Emit("$0.ERROR_TRACKING_KEY")>]
    abstract errorTrackingKey: string option

[<Emit("new URL($0).pathname")>]
let pathname (url: string) : string = jsNative

[<Emit("Date.now() / 1000 | 0")>]
let nowSeconds () : float = jsNative

[<Emit("crypto.randomUUID()")>]
let newId () : string = jsNative

[<Emit("btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array($0)))).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, '')")>]
let randomToken (bytes: int) : string = jsNative

[<Emit("crypto.subtle.digest('SHA-256', new TextEncoder().encode($0)).then(d => Array.from(new Uint8Array(d), b => b.toString(16).padStart(2, '0')).join(''))")>]
let sha256 (value: string) : JS.Promise<string> = jsNative

[<Emit("new URLSearchParams($0).get($1)")>]
let formValue (body: string) (name: string) : string option = jsNative

[<Emit("new Response($0, { status: $1, headers: $2 })")>]
let private createResponse (body: objnull) (status: int) (headers: obj) : Response = jsNative

[<Emit("Object.fromEntries($0)")>]
let private fromEntries (pairs: (string * string) array) : obj = jsNative

let respond (status: int) (headers: (string * string) list) (body: string option) =
    let content: objnull =
        match body with
        | Some text -> box text
        | None -> null

    createResponse content status (fromEntries (Array.ofList headers))

[<Emit("$0.byteLength")>]
let private byteLength (chunk: obj) : int = jsNative

[<Emit("new Blob($0).text()")>]
let private decode (chunks: obj array) : JS.Promise<string> = jsNative

let readText (limit: int) (request: Request) : Async<string option> =
    async {
        match request.body with
        | None -> return Some ""
        | Some stream ->
            let reader = stream.getReader ()
            let chunks = ResizeArray<obj>()
            let mutable size = 0
            let mutable finished = false

            while not finished && size <= limit do
                let! chunk = reader.read () |> Async.AwaitPromise

                if chunk.``done`` then
                    finished <- true
                else
                    size <- size + byteLength chunk.value
                    chunks.Add chunk.value

            if size > limit then
                do! reader.cancel () |> Async.AwaitPromise
                return None
            else
                let! text = decode (chunks.ToArray()) |> Async.AwaitPromise
                return Some text
    }

[<Emit("fetch($0, { method: $1, headers: $2, body: $3, redirect: $4, signal: AbortSignal.timeout(5000) })")>]
let private fetchWith (url: string) (method: string) (headers: obj) (body: objnull) (redirect: string) : JS.Promise<Response> = jsNative

let private sendWith (redirect: string) (method: string) (url: string) (headers: (string * string) list) (body: string option) =
    let content: objnull =
        match body with
        | Some text -> box text
        | None -> null

    fetchWith url method (fromEntries (Array.ofList headers)) content redirect |> Async.AwaitPromise

let send = sendWith "follow"
let sendDirect = sendWith "manual"

[<Emit("(() => { try { const parts = new Intl.DateTimeFormat('en-US', { timeZone: $0, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' }).formatToParts(new Date($1 * 1000)); return ['year', 'month', 'day', 'hour', 'minute', 'second'].map(type => Number(parts.find(part => part.type === type).value)); } catch { return null; } })()")>]
let private zonedParts (timeZone: string) (instant: float) : int array option = jsNative

let clock: Time.Clock =
    fun timeZone instant ->
        match zonedParts timeZone instant with
        | Some [| year; month; day; hour; minute; second |] ->
            Some
                { Year = year
                  Month = month
                  Day = day
                  Hour = hour % 24
                  Minute = minute
                  Second = second }
        | _ -> None

[<Emit("$0 instanceof Error ? $0.name : 'Error'")>]
let errorName (failure: exn) : string = jsNative

[<Emit("(() => { try { return $0 instanceof Error ? $0.message : String($0); } catch { return 'Unknown error'; } })()")>]
let errorMessage (failure: exn) : string = jsNative

[<Emit("$0 != null && typeof $0.stack === 'string' ? $0.stack : undefined")>]
let errorStack (failure: exn) : string option = jsNative

[<Emit("new Date().toISOString()")>]
let isoNow () : string = jsNative

let log (event: string) = JS.console.log (JS.JSON.stringify {| event = event |})
