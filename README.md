# dataline - Network Connectivity

dataline tells you whether your internet works and, when it doesn't, where it stops and what to try next. It runs on iPhone and as a Mac menu bar app.

When a café, hotel or airport Wi‑Fi needs you to sign in, dataline says so and opens the sign‑in page with one button.

## How it decides

Each check runs at the same time, then one rule picks a single verdict. The rule lives in `Core/Sources/DatalineCore/Verdict.swift` and its tests.

| Check | How |
| --- | --- |
| Connected | `NWPathMonitor` interface type. On Mac, CoreWLAN adds the signal strength. |
| Router | The default gateway from the routing table, pinged over ICMP. |
| Sign‑in page | Plain HTTP to Apple, Google and Microsoft's connectivity URLs. Two of three redirecting or returning the wrong body means a sign‑in page. |
| Name lookups | `getaddrinfo` for apple.com, cloudflare.com and google.com. |
| Internet by address | TCP to 1.1.1.1 and 8.8.8.8 on port 443. |
| Secure websites | HTTPS to Apple, Google and Cloudflare test URLs. |
| Quality | 10 pings each to the router and 1.1.1.1, when the internet works. |
| Speed | 25 MB down from and 10 MB up to speed.cloudflare.com, only when you tap. |

Call quality is good at 150 ms delay or less, 30 ms jitter or less and 1% loss or less, and poor above 300 ms, 50 ms or 3%.

## Layout

| Path | Contents |
| --- | --- |
| `Core/` | `DatalineCore`: facts, the verdict rule, advice text, quality math and the copyable report. Builds and tests on Linux and macOS. |
| `Sources/DatalineKit` | The probes, using Network, CoreWLAN and BSD sockets. |
| `Sources/DatalineUI` | The shared SwiftUI screen. |
| `Sources/Dataline` | The iPhone app, built with xtool. |
| `Sources/DatalineMac` | The Mac menu bar app. |
| `docs/spec.md` | The product spec. |

## Build and test

```bash
swift test --package-path Core
scripts/sim run              # iPhone simulator on minith
scripts/sim run -demo signIn # a fixed sample: working, signIn, offline, providerDown, names, slow
scripts/mac run              # Mac menu bar app on minith
```

`scripts/sim` and `scripts/mac` build over SSH on the Mac named in `DATALINE_SIM_HOST` and `DATALINE_MAC_HOST`, which default to `minith`. Set either to an empty string to build on this machine.

## Known limits

- The network name shows as "Wi‑Fi" until the app asks for Location access, which macOS and iOS need before they reveal it.
- iOS gives apps no Wi‑Fi signal strength.
- Name lookups can be answered from the system cache, so a DNS outage that starts after a recent lookup may show as "Something is blocking websites".
- The Mac build is ad‑hoc signed and runs only on the Mac that built it.
