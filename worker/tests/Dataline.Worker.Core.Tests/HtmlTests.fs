module Dataline.Worker.Core.Tests.HtmlTests

open Xunit
open Dataline.Worker.Core.Html

[<Fact>]
let ``text and attribute values are escaped`` () =
    let rendered = render (el "a" [ "title", "\"><script>" ] [ text "<img src=x onerror='a'>&" ])

    Assert.Equal(
        "<a title=\"&quot;&gt;&lt;script&gt;\">&lt;img src=x onerror=&#39;a&#39;&gt;&amp;</a>",
        rendered
    )
