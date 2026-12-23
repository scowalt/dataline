module Dataline.Worker.Core.Tests.JsonTests

open Xunit
open Dataline.Worker.Core.Json

[<Fact>]
let ``parse reads nested values`` () =
    Assert.Equal(
        Some(JObject [ "a", JArray [ JNumber 1.5; JNull; JBool true; JString "x" ] ]),
        parse """{"a":[1.5,null,true,"x"]}"""
    )

[<Theory>]
[<InlineData("")>]
[<InlineData("{")>]
[<InlineData("{\"a\":}")>]
[<InlineData("[1,]")>]
[<InlineData("nope")>]
let ``parse rejects malformed text`` (source: string) = Assert.Equal(None, parse source)

[<Fact>]
let ``parse rejects nesting deeper than the limit`` () =
    let deep = System.String('[', 40) + System.String(']', 40)
    Assert.Equal(None, parse deep)

[<Fact>]
let ``serialize escapes control characters and quotes`` () =
    Assert.Equal("\"a\\\"\\\\\\n\\u0001\"", serialize (JString "a\"\\\n\u0001"))
