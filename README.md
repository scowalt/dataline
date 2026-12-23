# dataline - Network Connectivity

dataline tells you whether your internet works and, when it doesn't, where it stops and what to try next. It runs on iPhone and as a Mac menu bar app.

When a café, hotel or airport Wi‑Fi needs you to sign in, dataline says so and opens the sign‑in page with one button.

## How it decides

Each check runs at the same time, then one rule picks a single verdict. The rule lives in `Core/Sources/DatalineCore/Verdict.swift` and its tests.

| Check | How |
| --- | --- |
| Connected | `NWPathMonitor` interface type. On Mac, CoreWLAN adds the signal strength. |
| Router | The default gateway from the routing table, pinged over ICMP. |
| Sign‑in page | Plain HTTP to Apple, Google, Microsoft, Firefox and Ubuntu's connectivity URLs. When a secure website fails, one of them redirecting, or two returning the wrong body, means a sign‑in page. |
| Name lookups | `getaddrinfo` for a new random name under each of `dnscheck.scowalt.com`, `1-1-1-1.sslip.io` and `1-1-1-1.nip.io`, which answer any name. A name nobody looked up before can't come from a cache, so each lookup proves DNS works now. The three zones have different DNS operators, so one outage still leaves 2 of 3, which counts as working. |
| Internet by address | TCP to 1.1.1.1 and 8.8.8.8 on port 443. |
| Secure websites | HTTPS to Cloudflare, Wikipedia and Amazon's checkip. Sign‑in networks, such as United's Starlink Wi‑Fi, can let Apple's and Google's sites through before you sign in, so none of these belong to Apple or Google. |
| Quality | 10 pings each to the router and 1.1.1.1, when the internet works. |
| Provider | When the internet works: Cloudflare's `speed.cloudflare.com/meta` names the network that owns your public address, PeeringDB gives its short name and website, and Google's favicon service gives its logo for the Internet step. Through a VPN, Cloudflare's city for that address shows under it. |
| VPN | A VPN is on when a tunnel interface (`utun`, `ipsec`, `ppp`, `tun`, `tap` or `wg`) has an IPv4 address that isn't link-local. Carrier calling and Apple's own tunnels have only IPv6 addresses, so they don't count. Traffic goes through the VPN when the address the system picks to reach 192.0.2.1, a documentation address no DNS service uses, belongs to that tunnel. Picking it sends no packets. The chain then draws the line to the provider as a VPN tunnel, and a slow verdict lists turning the VPN off first. |
| Speed | 25 MB down from and 10 MB up to speed.cloudflare.com, only when you tap. |

Call quality is good at 150 ms delay or less, 30 ms jitter or less and 1% loss or less, and poor above 300 ms, 50 ms or 3%.

## Call watch

The Mac code can record a call and say which part of the connection failed. Nothing in the app starts it on its own yet.

Once a second it pings the router, a modem or second home router if there is one, the internet provider's first machine, and 1.1.1.1 and 8.8.8.8. The failed part is the nearest one that is bad along with everything farther than it. A part that never answered while the connection worked doesn't count. If the Wi‑Fi connection drops after things already stopped answering, what failed before the drop still decides. If the drop comes first, a weak signal means Wi‑Fi and a strong one means Wi‑Fi or router, since a router that loses power takes the Wi‑Fi with it. The rule and its tests are in `Core/Sources/DatalineCore/Attribution.swift` and `CallWatch.swift`. Records are JSON files in `Calls` under the app's Application Support folder.

Debug builds can record without a call, and can fake a failure of one part and everything past it:

```bash
scripts/mac run -watch 60
scripts/mac run -watch 60 -fault ispEdge@20-35   # router, homeBox, ispEdge or internet; seconds from the start
```

## Layout

| Path | Contents |
| --- | --- |
| `Core/` | `DatalineCore`: facts, the verdict rule, advice text, quality math and the copyable report. Builds and tests on Linux and macOS. |
| `Sources/DatalineKit` | The probes, using Network, CoreWLAN and BSD sockets. |
| `Sources/DatalineUI` | The shared SwiftUI screen. |
| `Sources/Dataline` | The iPhone app, built with xtool. |
| `Mac/` | The Mac menu bar app: an XcodeGen project around `Mac/Sources`. |
| `docs/spec.md` | The product spec. |

## Build and test

```bash
swift test --package-path Core
scripts/sim run              # iPhone simulator on minith
scripts/sim run -demo signIn # a fixed sample: working, mobile, signIn, offline, providerDown, names, slow, vpn, vpnBypassed
scripts/mac run              # Mac menu bar app on minith
```

`scripts/sim` and `scripts/mac` build over SSH on the Mac named in `DATALINE_SIM_HOST` and `DATALINE_MAC_HOST`, which default to `minith`. Set either to an empty string to build on this machine. Run `scripts/sim shutdown` when you finish with the simulator. Each booted simulator runs over 150 processes on the Mac, and a few left running use up the per-user process limit on minith, which then refuses every SSH command.

## TestFlight

Every push to `main`, and a scheduled run on the 1st and 15th of each month, builds both apps, signs them for the App Store and uploads them to TestFlight as App Store Connect app "dataline - Network Connectivity". The iPhone build and the Mac build share the bundle ID `com.scowalt.dataline`. `VERSION` holds the version number; the build number is the workflow run.

One-time setup, with an App Store Connect team API key (App Manager role) in `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH`:

1. `scripts/appstore ids` registers the App ID `com.scowalt.dataline`.
2. In App Store Connect, create the app with that bundle ID for iOS and macOS, and add yourself to an internal testing group.
3. `scripts/appstore mac` adds macOS to the app record if it's missing.
4. `scripts/appstore signing` writes the Apple Distribution and Mac Installer certificates and the two App Store profiles to `~/.config/dataline/signing`. It reuses a certificate whose key is already there.
5. `scripts/appstore secrets` stores the key, certificates and profiles in the `testflight` environment, which only `main` can use.

`scripts/appstore renew` repeats steps 4 and 5 when a certificate is within 30 days of expiring or a profile has changed, and prints nothing otherwise. A monthly bb automation on beegent, "dataline: renew App Store signing" in the dataline project, runs it from `origin/main` on the 3rd at 9:47 New York time and sends a push notification when it renews or fails.

## Known limits

- The network name shows as "Wi‑Fi" until you tap "Show network name" and allow Location access, which iOS and macOS require before they reveal it. On iPhone it also needs the Access Wi‑Fi Information entitlement, which only App Store signing adds, so simulator builds always show "Wi‑Fi".
- iOS gives apps no Wi‑Fi signal strength.
- macOS can hide menu bar icons behind the notch or in System Settings > Menu Bar. Opening dataline from Finder or TestFlight always shows its window, so it stays reachable.
- A sign‑in network that lets Cloudflare, Wikipedia or Amazon through before you sign in can still look like working internet.
- Name lookups need two of the three wildcard zones up. If two operators are down at once, dataline says website names aren't being looked up.
- dataline says "VPN", not the VPN app's name, because iOS doesn't tell other apps which VPN is on. It checks only the IPv4 route, and iCloud Private Relay, which isn't a tunnel interface, shows as direct.
