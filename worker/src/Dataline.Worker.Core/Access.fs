module Dataline.Worker.Core.Access

open Dataline.Worker.Core.Json

type Settings =
    { Issuer: string
      Audiences: string list }

let settings (issuer: string option) (audiences: string option) : Settings option =
    let issuer = (defaultArg issuer "").Trim().TrimEnd('/')

    let audiences =
        (defaultArg audiences "").Split ','
        |> Array.map (fun value -> value.Trim())
        |> Array.filter (fun value -> value <> "")
        |> List.ofArray

    if issuer = "" || audiences.IsEmpty then None
    else Some { Issuer = issuer; Audiences = audiences }

let certsUrl (settings: Settings) =
    $"{settings.Issuer}/cdn-cgi/access/certs"

let acceptedKey (settings: Settings) (now: float) (header: Json) (payload: Json) : string option =
    let audiences =
        match field "aud" payload with
        | JArray values -> values
        | value -> [ value ]

    let audienceMatches =
        audiences
        |> List.exists (fun value ->
            match value with
            | JString audience -> List.contains audience settings.Audiences
            | _ -> false)

    let current =
        match field "exp" payload with
        | JNumber expires -> expires > now
        | _ -> false

    let started =
        match field "nbf" payload with
        | JNumber notBefore -> notBefore <= now + 60.0
        | _ -> true

    match field "alg" header, field "kid" header with
    | JString "RS256", JString kid when
        audienceMatches && current && started && field "iss" payload = JString settings.Issuer
        ->
        Some kid
    | _ -> None
