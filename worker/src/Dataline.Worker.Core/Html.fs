module Dataline.Worker.Core.Html

open System.Text

type Node =
    | Element of tag: string * attributes: (string * string) list * children: Node list
    | Text of string
    | Stylesheet of nonce: string * css: string
    | Script of nonce: string * code: string

let el tag attributes children = Element(tag, attributes, children)
let text value = Text value
let cls name = "class", name

let private voids = set [ "br"; "img"; "input"; "link"; "meta" ]

let escape (value: string) =
    value
        .Replace("&", "&amp;")
        .Replace("<", "&lt;")
        .Replace(">", "&gt;")
        .Replace("\"", "&quot;")
        .Replace("'", "&#39;")

let rec private write (out: StringBuilder) (node: Node) =
    let append (value: string) = out.Append(value) |> ignore

    match node with
    | Text value -> append (escape value)
    | Stylesheet(nonce, css) ->
        append $"<style nonce=\"{escape nonce}\">"
        append css
        append "</style>"
    | Script(nonce, code) ->
        append $"<script nonce=\"{escape nonce}\">"
        append code
        append "</script>"
    | Element(tag, attributes, children) ->
        append ("<" + tag)

        for name, value in attributes do
            append (" " + name + "=\"")
            append (escape value)
            append "\""

        append ">"

        if not (voids.Contains tag) then
            for child in children do
                write out child

            append ("</" + tag + ">")

let render (node: Node) =
    let out = StringBuilder()
    write out node
    out.ToString()

let document (node: Node) = "<!doctype html>" + render node
