# 1. Call report Worker dependencies

Status: accepted.

The call report Worker in `worker/` is F# compiled by Fable, on Cloudflare Workers with D1, like `scowalt/shipline`.
These packages are outside the standard stack of the [dependency standard](https://github.com/scowalt/docs/blob/main/standards/dependencies.md):

| Package | Version | Why | Instead of |
| --- | --- | --- | --- |
| `fable` (.NET tool) | 5.27.0 | Compiles the Worker's F# to JavaScript. | Writing the Worker in TypeScript, which splits the domain model from the tests Scott's other Workers use. |
| `Fable.Core` | 5.6.1 | Fable's bindings to JavaScript. | None; Fable needs it. |
| `wrangler` | 4.162.0 | Runs the Worker locally with D1, applies migrations and deploys. | Calling Cloudflare's APIs directly, which gives no local runtime to test against. |

Versions are exact and locked in `bun.lock` and `packages.lock.json`. Install scripts are off. Updates are not merged automatically.

Bun is the runtime. `wrangler dev`, which the integration tests start, runs on the pinned Node, because Bun can't serve it ([oven-sh/bun#39247](https://github.com/oven-sh/bun/issues/39247), still failing on Bun 1.4.5). This is the exception the JavaScript runtime standard allows.
