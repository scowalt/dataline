module Dataline.Worker.Access

open System
open Fable.Core
open Fable.Core.JsInterop
open Dataline.Worker.Platform
open Dataline.Worker.Core

[<Emit("atob($0.replace(/-/g, '+').replace(/_/g, '/'))")>]
let private decodeBase64Url (value: string) : string = jsNative

[<Emit("Uint8Array.from(atob($0.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0))")>]
let private bytesOf (value: string) : obj = jsNative

[<Emit("new TextDecoder().decode(Uint8Array.from($0, c => c.charCodeAt(0)))")>]
let private utf8 (binary: string) : string = jsNative

[<Emit("crypto.subtle.importKey('jwk', { kty: $0.kty, n: $0.n, e: $0.e, alg: 'RS256', ext: true }, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']).then(key => crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, $1, new TextEncoder().encode($2)))")>]
let private verifySignature (jwk: obj) (signature: obj) (signed: string) : JS.Promise<bool> = jsNative

[<Emit("$0.json()")>]
let private json (response: Response) : JS.Promise<obj> = jsNative

type private CertCache =
    { Url: string
      FetchedAt: float
      Keys: obj array }

let mutable private cache: CertCache option = None

let private freshFor = 3600.0
let private refetchAfter = 60.0

let private fetchKeys (url: string) (now: float) =
    async {
        let! response = send "GET" url [] None

        if not response.ok then
            failwith $"Access certificates returned {response.status}"

        let! body = json response |> Async.AwaitPromise
        let keys: obj array = if isNull body?keys then [||] else body?keys
        cache <- Some { Url = url; FetchedAt = now; Keys = keys }
        return keys
    }

let private keyFor (url: string) (kid: string) (now: float) =
    async {
        let find (keys: obj array) =
            keys |> Array.tryFind (fun key -> unbox<string> key?kid = kid)

        match cache with
        | Some cached when cached.Url = url && now - cached.FetchedAt < freshFor ->
            match find cached.Keys with
            | Some key -> return Some key
            | None when now - cached.FetchedAt < refetchAfter -> return None
            | None ->
                let! keys = fetchKeys url now
                return find keys
        | _ ->
            let! keys = fetchKeys url now
            return find keys
    }

let private part (encoded: string) =
    try
        Json.parse (utf8 (decodeBase64Url encoded))
    with _ ->
        None

let private signatureBytes (encoded: string) =
    try
        Some(bytesOf encoded)
    with _ ->
        None

let allows (env: Env) (request: Request) =
    async {
        match Access.settings env.accessIssuer env.accessAudience, request.headers.get "cf-access-jwt-assertion" with
        | Some settings, Some token ->
            match token.Split '.' with
            | [| header; payload; signature |] ->
                match part header, part payload, signatureBytes signature with
                | Some headerJson, Some payloadJson, Some bytes ->
                    let now = nowSeconds ()

                    match Access.acceptedKey settings now headerJson payloadJson with
                    | None -> return false
                    | Some kid ->
                        match! keyFor (Access.certsUrl settings) kid now with
                        | None -> return false
                        | Some key ->
                            return! verifySignature key bytes $"{header}.{payload}" |> Async.AwaitPromise
                | _ -> return false
            | _ -> return false
        | _ -> return false
    }
