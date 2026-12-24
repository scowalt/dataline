module Dataline.Worker.Core.Tests.ErrorTrackingTests

open Xunit
open Dataline.Worker.Core

[<Theory>]
[<InlineData("bad token Bearer abc123", "abc123")>]
[<InlineData("code dGhpcyBpcyBhIHNlY3JldA-_x12 was used", "dGhpcyBpcyBhIHNlY3JldA")>]
[<InlineData("fetch https://dataline.example/join/AbCd1234 failed", "AbCd1234")>]
[<InlineData("no route to 192.168.1.1", "192.168.1.1")>]
[<InlineData("no route to fe80::1ff:fe23:4567:890a", "fe23")>]
[<InlineData("body was {\"provider\":\"Example ISP\"}", "Example ISP")>]
let ``tokens, codes, addresses and bodies are scrubbed`` (message: string) (secret: string) =
    Assert.DoesNotContain(secret, ErrorTracking.scrub message)

[<Fact>]
let ``reporting is off until both settings exist`` () =
    Assert.Equal(None, ErrorTracking.destination (Some "https://us.i.posthog.com") None)
    Assert.Equal(None, ErrorTracking.destination None (Some "phc_x"))
    Assert.True((ErrorTracking.destination (Some "https://us.i.posthog.com") (Some "phc_x")).IsSome)
