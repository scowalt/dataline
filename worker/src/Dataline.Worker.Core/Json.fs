module Dataline.Worker.Core.Json

open System
open System.Text

type Json =
    | JNull
    | JBool of bool
    | JNumber of float
    | JString of string
    | JArray of Json list
    | JObject of (string * Json) list

let field (name: string) (json: Json) =
    match json with
    | JObject fields ->
        fields
        |> List.tryFind (fun (key, _) -> key = name)
        |> Option.map snd
        |> Option.defaultValue JNull
    | _ -> JNull

let maxDepth = 16

exception private TooDeep

#if FABLE_COMPILER
open Fable.Core

[<Emit("JSON.parse($0)")>]
let private platformParse (source: string) : obj = jsNative

[<Emit("$0 === null ? 0 : typeof $0 === 'boolean' ? 1 : typeof $0 === 'number' ? 2 : typeof $0 === 'string' ? 3 : Array.isArray($0) ? 4 : 5")>]
let private kindOf (value: obj) : int = jsNative

[<Emit("Object.entries($0)")>]
let private entries (value: obj) : (string * obj) array = jsNative

let rec private convert (depth: int) (value: obj) : Json =
    if depth > maxDepth then
        raise TooDeep

    match kindOf value with
    | 0 -> JNull
    | 1 -> JBool(unbox value)
    | 2 -> JNumber(unbox value)
    | 3 -> JString(unbox value)
    | 4 -> JArray [ for item in (unbox<obj array> value) -> convert (depth + 1) item ]
    | _ -> JObject [ for key, item in entries value -> key, convert (depth + 1) item ]

let parse (source: string) : Json option =
    try
        Some(convert 0 (platformParse source))
    with _ ->
        None
#else
open System.Text.Json

let rec private convert (depth: int) (element: JsonElement) : Json =
    if depth > maxDepth then
        raise TooDeep

    match element.ValueKind with
    | JsonValueKind.True -> JBool true
    | JsonValueKind.False -> JBool false
    | JsonValueKind.Number -> JNumber(element.GetDouble())
    | JsonValueKind.String -> JString(element.GetString() |> Option.ofObj |> Option.defaultValue "")
    | JsonValueKind.Array -> JArray [ for item in element.EnumerateArray() -> convert (depth + 1) item ]
    | JsonValueKind.Object ->
        JObject [ for property in element.EnumerateObject() -> property.Name, convert (depth + 1) property.Value ]
    | _ -> JNull

let parse (source: string) : Json option =
    try
        use document = JsonDocument.Parse source
        Some(convert 0 document.RootElement)
    with _ ->
        None
#endif

let quoted (text: string) : string =
    let out = StringBuilder("\"")

    for c in text do
        match c with
        | '"' -> out.Append("\\\"") |> ignore
        | '\\' -> out.Append("\\\\") |> ignore
        | '\n' -> out.Append("\\n") |> ignore
        | '\r' -> out.Append("\\r") |> ignore
        | '\t' -> out.Append("\\t") |> ignore
        | c when c < ' ' -> out.Append("\\u" + (int c).ToString("x4")) |> ignore
        | c -> out.Append(c) |> ignore

    out.Append("\"").ToString()

let rec serialize (json: Json) : string =
    match json with
    | JNull -> "null"
    | JBool value -> if value then "true" else "false"
    | JNumber number ->
        if Double.IsNaN number || Double.IsInfinity number then
            "null"
        else
            string number
    | JString text -> quoted text
    | JArray values -> "[" + (values |> List.map serialize |> String.concat ",") + "]"
    | JObject fields ->
        "{"
        + (fields
           |> List.map (fun (name, value) -> quoted name + ":" + serialize value)
           |> String.concat ",")
        + "}"

let optional (encode: 'a -> Json) (value: 'a option) : Json =
    value |> Option.map encode |> Option.defaultValue JNull
