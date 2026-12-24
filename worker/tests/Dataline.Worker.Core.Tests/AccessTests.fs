module Dataline.Worker.Core.Tests.AccessTests

open Xunit
open Dataline.Worker.Core
open Dataline.Worker.Core.Json

let private settings = (Access.settings (Some "https://team.example") (Some "aud-a, aud-b")).Value
let private header = JObject [ "alg", JString "RS256"; "kid", JString "k1" ]

let private payload aud iss exp =
    JObject [ "aud", aud; "iss", JString iss; "exp", JNumber exp ]

[<Fact>]
let ``a current token for this application is accepted`` () =
    let claims = payload (JArray [ JString "aud-b" ]) "https://team.example" 200.0
    Assert.Equal(Some "k1", Access.acceptedKey settings 100.0 header claims)

[<Theory>]
[<InlineData("other", "https://team.example", 200.0)>]
[<InlineData("aud-a", "https://evil.example", 200.0)>]
[<InlineData("aud-a", "https://team.example", 100.0)>]
let ``a wrong audience, issuer or expiry is refused`` (aud: string) (iss: string) (exp: float) =
    Assert.Equal(None, Access.acceptedKey settings 100.0 header (payload (JString aud) iss exp))

[<Fact>]
let ``another signing algorithm is refused`` () =
    let claims = payload (JString "aud-a") "https://team.example" 200.0
    let unsigned = JObject [ "alg", JString "none"; "kid", JString "k1" ]
    Assert.Equal(None, Access.acceptedKey settings 100.0 unsigned claims)

[<Theory>]
[<InlineData("", "aud")>]
[<InlineData("https://team.example", "")>]
[<InlineData("https://team.example", " , ")>]
let ``missing configuration gives no settings`` (issuer: string) (audiences: string) =
    Assert.Equal(None, Access.settings (Some issuer) (Some audiences))
