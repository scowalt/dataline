module Dataline.Worker.Core.Tests.RoutingTests

open Xunit
open Dataline.Worker.Core.Routing

let private id = "0f8fad5b-d9cb-469f-a165-70867728950e"

[<Fact>]
let ``call ids are matched in either case and lowercased`` () =
    Assert.Equal(Device(PutCall id), route "PUT" $"/v1/calls/{id.ToUpperInvariant()}")
    Assert.Equal(Owner(CallPage id), route "GET" $"/calls/{id}")
    Assert.Equal(NotFound, route "PUT" "/v1/calls/not-a-uuid")

[<Fact>]
let ``owner pages and actions are separate from the public routes`` () =
    Assert.Equal(Owner Overview, route "GET" "/")
    Assert.Equal(OwnerDoes CreateLink, route "POST" "/links")
    Assert.Equal(OwnerDoes DeleteDevice, route "POST" "/links/delete")
    Assert.Equal(RedeemLink, route "POST" "/v1/link")
    Assert.Equal(MethodNotAllowed "POST", route "GET" "/links/revoke")

[<Fact>]
let ``route names never carry a code or an id`` () =
    Assert.Equal("/join/{code}", template (route "GET" "/join/secretsecretsecretsecret"))
    Assert.Equal("/calls/{id}", template (route "GET" $"/calls/{id}"))

[<Fact>]
let ``a join link also works with a trailing slash`` () =
    Assert.Equal(Join "secretsecretsecretsecret", route "GET" "/join/secretsecretsecretsecret/")
    Assert.Equal(NotFound, route "GET" "/join//")
