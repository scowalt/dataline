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

On Wi‑Fi, if internet traffic goes through a VPN and dataline detects a sign‑in page or can't load any secure website, it warns that the VPN may be hiding the page. In Tailscale, set **Exit Node** to **None**, sign in, then select the exit node again. The warning doesn't appear when Tailscale leaves internet traffic on the direct route. Dataline never changes VPN settings.

Call quality is good at 150 ms delay or less, 30 ms jitter or less and 1% loss or less, and poor above 300 ms, 50 ms or 3%.

## Call watch and sharing

On a Mac that has been linked, dataline watches Zoom calls, says on screen how to get back on the call when the connection drops, and sends a report of each call to the person who sent the link. An unlinked dataline records and sends nothing. iPhone has none of this.

A call starts when a Zoom process uses the microphone, or has played sound for 20 seconds without a break, for someone who joins muted. It ends 15 seconds after Zoom stops using both. Each change of Zoom's microphone and speaker use is logged under the `calls` category, as on or off and nothing else.

During a call, dataline pings the router, a modem or second home router if there is one, the internet provider's first machine, and 1.1.1.1 and 8.8.8.8 once a second. An outage starts after 3 seconds with no answer from the internet. A degraded spell needs the last 60 seconds to be poor for calls by the limits above, with at least 5 lost seconds, or 5 that took over 300 ms or jumped by more than 50 ms, and clearly more of them than this call usually has. A delay that rises and stays within those limits is never a drop. A spell ends when the last 60 seconds are no longer poor.

The failed part is the first one past everything that still works. Each part is compared with how it behaved while this call was healthy, so a provider machine that always ignores half its pings is not a failure. Usual delays come from the last healthy minute, so a lasting change becomes the new usual:

| The part | Counts as |
| --- | --- |
| Clearly does better than the internet does in the same seconds, and no worse than usual | working |
| Clearly does worse than usual, in the same seconds as the internet | failing |
| Has trouble of its own at other times, or there are too few pings to tell | not evidence |

"Clearly" is a Fisher exact test. When the evidence can't separate two parts, the answer names both or says what isn't known. An outage usually gets its name after 5 seconds, and a shorter one stays unnamed.

A drop that starts while the Mac is on a phone's hotspot says nothing about the home, so it is never put on a home part: the screen says the phone's connection is the trouble, and the report says `phoneHotspot`. The network counts as a hotspot when macOS marks it expensive or its router address is in 172.20.10.0/28, which iPhones use. A drop that started at home keeps its cause when the Mac then moves to the hotspot. A hotspot drop ends when the Mac leaves the hotspot; if the other network is still down, that is a new drop, named only on what that network has shown. The gap while the Mac switches, either way and up to 15 seconds, isn't a drop of its own.

When everything from the router outward fails:

- Wi‑Fi, if the signal fell (15 dB, or 8 dB to below -75 dBm), the noise rose 10 dB, or the router still answers some pings while the link rate is at a quarter of its usual value. If the call was never healthy, a signal below -75 dBm is enough while the router still answers some pings.
- The router, if the Wi‑Fi network itself went away: the Mac lost it with a steady signal above -75 dBm and a clean minute before, and stayed without it for 30 seconds while its Wi‑Fi was on. Turning Wi‑Fi off, rejoining or moving to another network ends that proof. On a cable, always the router.
- Otherwise Wi‑Fi or router. A router that goes silent while the Mac stays joined looks the same as a stalled Wi‑Fi.

If the Wi‑Fi connection drops after an outage was named, the name stays. If it drops first, the answer is Wi‑Fi when the radio had changed as above, and otherwise Wi‑Fi or router until those 30 seconds pass. After the Mac wakes, an outage can't start until the internet has answered once or 30 seconds have passed.

The rule is in `Core/Sources/DatalineCore/Attribution.swift` and `Evidence.swift`. `Core/Tests/DatalineCoreTests/Simulation` simulates a home where the true cause is known, and `SituationTests` checks that no answer blames another part and that the right answer is given often enough, 200 seeded calls for each situation, or 100 in CI unless the workflow is run by hand. It prints a table of the answers. `SITUATION_RUNS=2000` and `SITUATION_FIRST_RUN=100000` change how many calls and which seeds.

### Linking

A `dataline://link?code=…` link opens a consent screen. Nothing is requested until Share. Share exchanges the code for a token, which is kept in the Keychain, and by default makes dataline open at login without showing a window. The switch on the main screen stops watching, sending and check-ins at once and deletes reports that haven't been sent. "Remove this link" also ends the device on the server, forgets the token and turns off open at login if dataline turned it on.

### What is sent

One report per call, updated when a drop ends and when the call ends, and a check-in once a day. The format is `CallReport` in Core. It holds the times, the drops and their likely causes, Wi‑Fi signal strength, reply times and addresses along the path, the provider's name and AS number, the time zone and the app version. It never holds the Wi‑Fi network's name, the Mac's public address, location, anything about the meeting, or audio or video.

Records wait as JSON files in `Reports` under the app's Application Support folder until the server accepts them, for at most 14 days. A failed send is retried after 5 seconds, 30 seconds, 2 minutes and then every 5 minutes, and when the network changes. A record left open by a crash is closed at its last beat and sent at the next launch. A 401, or a token that is gone from the Keychain, ends sharing until a new link is opened; a Keychain that is only locked is tried again. A 400, 404 or 413 for a finished call is final, so that report is dropped and the screen says it couldn't be sent.

The Mac's **Share** screen also lists this under **Sent**:

> If dataline can't read or save a report while sharing is on, PostHog gets the error type, macOS and dataline's build number

Only Macs linked or deliberately relinked after this notice can send these errors. Updating the app, restarting it or turning sharing back on doesn't opt in an older link. The Mac saves a versioned fingerprint of the link's Keychain token, not the token itself, in local preferences. Pausing cancels pending errors. Removing the link, starting a new link attempt or receiving a refusal clears consent. The Mac sends each type at most once per uninterrupted sharing session. It never saves errors for later or retries them. No call details, network addresses or device identifiers go in the error report.

### Debug builds

```bash
scripts/mac run -server https://example.test   # use another server; release builds ignore it
scripts/mac run -watch 60                       # treat the launch as a call of this length
scripts/mac run -watch 60 -fault ispEdge@20-35  # router, homeBox, ispEdge or internet; seconds from the start
scripts/mac run -demo working -call isp         # a fixed call screen, with no requests
scripts/mac run -appearance dark                # or light
scripts/mac run -atLogin                        # start the way a login item does, with no window
scripts/mac run -screenHeight 800               # fit windows as if the screen were this tall
```

A debug build without `-server` uses `https://dataline.scowalt.com`. On a Mac that isn't linked, `-watch` writes its record to `Calls` and quits without sending it. `-call` takes any case of `CallSample`, such as `consent`, `wifiWeak`, `wifiInterference`, `cantTellYet`, `sent`, `waiting`, `paused` or `refused`.

## Layout

| Path | Contents |
| --- | --- |
| `Core/` | `DatalineCore`: facts, the verdict rule, advice text, quality math, the copyable report, call attribution, the call report format and the call screen's text. `DatalineSharing`: the report outbox and the linking state. Both build and test on Linux and macOS. |
| `Sources/DatalineKit` | The probes, using Network, CoreWLAN and BSD sockets, plus Zoom call detection, the Keychain and open at login on Mac. |
| `Sources/DatalineUI` | The shared SwiftUI screen, and the Mac's consent and call screens. |
| `Sources/Dataline` | The iPhone app, built with xtool. |
| `Mac/` | The XcodeGen project with the Mac menu bar app, around `Mac/Sources`, and the installer. |
| `Installer/` | `Install dataline.app`, which other people download. `Sources` holds what it decides and how it copies, `App` the app around it. |
| `docs/spec.md` | The product spec. |

## Build and test

```bash
swift test --package-path Core
swift test --package-path Installer   # on a Mac
scripts/sim run              # iPhone simulator on minith
scripts/sim run -demo signIn # a fixed sample: working, mobile, signIn, offline, providerDown, names, slow, vpn, vpnBypassed, vpnSignIn
scripts/mac run              # Mac menu bar app on minith
```

`scripts/sim` and `scripts/mac` build over SSH on the Mac named in `DATALINE_SIM_HOST` and `DATALINE_MAC_HOST`, which default to `minith`. Set either to an empty string to build on this machine. Run `scripts/sim shutdown` when you finish with the simulator. Each booted simulator runs over 150 processes on the Mac, and a few left running use up the per-user process limit on minith, which then refuses every SSH command.

## Direct download

Other people get dataline from <https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip>, without TestFlight or an Apple Account. The zip holds `Install dataline.app`. They open it once, macOS asks whether to open an app from the internet, and dataline opens.

The installer asks nothing and makes no network requests:

| It finds | It does |
| --- | --- |
| No dataline | Copies dataline to `/Applications`, or to `~/Applications` if that can't be written |
| An older download of dataline | Quits it, replaces it and opens the new one. Sharing, the token and open at login stay. |
| The same or a newer version, one from TestFlight, or one it can't change | Leaves it and opens it |
| A broken dataline that can still be identified by its bundle ID | Replaces it |
| Anything else with the name `dataline.app` | Leaves it and uses the other folder, or says that both names are taken |
| macOS older than 26, a damaged download, a full disk, or any other failure | Changes nothing and says in one window what to do |

It copies dataline next to its final place, checks the copy's signature, and swaps the two in one step, so a failure leaves the old copy or the new one, complete. The copy has no quarantine flag, because the person has already approved the notarized installer. It then makes sure that `dataline://` links open that copy.

The installer carries dataline as `Contents/Helpers/dataline.payload`. With the name `dataline.app`, macOS finds it inside Downloads and sends `dataline://` links to it.

### Automatic updates

If you installed the 0.2.0 download, open the new installer once. After that, leave dataline running and close its window. It updates in the menu bar without asking, even if you never linked it or turned off sharing. TestFlight and the App Store still manage their own updates.

The Mac download waits for 45 quiet seconds after launch, wake, or activity. It waits through a Zoom call, a report's final save, a link request, and changes to sharing. It checks for any microphone or speaker use by the Zoom app, even before a muted call counts for a report. It also looks for Zoom's meeting helper, not the idle Zoom app. It waits if it can't read audio activity. It doesn't listen to or record sound. A meeting in a browser, or one without computer audio or a recognizable meeting helper, can go undetected.

When quiet, dataline checks [the latest public release](https://api.github.com/repos/scowalt/dataline/releases/latest) and repeats every six hours. GitHub sees the request, including the network's public IP address, and the asset requested if there's an update. No sign-in, link code, token, or report goes to GitHub. The check uses no analytics service.

Only the direct download contains the update helper. The sandboxed app asks this signed helper to update its own copy in `/Applications` or `~/Applications`. It can't supply a path or a download address. The helper checks GitHub's SHA-256 digest before it reads the archive. It requires a newer version, both Mac architectures, a compatible macOS version, and notarized Developer ID signatures from the same team. It shares a lock with the manual installer.

The app checks again before the helper downloads the update, before it swaps the two copies, and before the old app quits. The new copy opens without taking focus and waits for the old one to finish. If it can't launch or a call starts in the meantime, the helper swaps the old copy back. A call starting mid-update only delays the next attempt until another quiet period. A failed check or launch waits 15 minutes and then requires another quiet period. If the app can't write to its folder, move it to a writable Applications folder or run the installer again between calls. No password prompt comes from the updater.

### Release

A push to `main` that changes the Mac app or the installer runs `.github/workflows/download.yml`. It builds both apps for Apple silicon and Intel, signs them with the Developer ID certificate, has Apple notarize them, staples the tickets, checks the finished zip and publishes it as a GitHub release. If a step fails, nothing is published.

```bash
scripts/mac-download version                           # the version the next release gets
scripts/mac-download build --unsigned 0.0.1 out.zip    # what a pull request builds
scripts/mac-download build 0.0.1 out.zip               # signed and notarized
scripts/mac-download check 0.0.1 out.zip               # contents, versions, no build paths, signatures, notarization, Gatekeeper
scripts/mac-download archive out.zip dataline.aar      # same stapled app as in the zip, for the updater
```

The release includes both `Install-dataline.zip` for people and `dataline.aar` for the helper. The latter is a raw Apple Archive of the same signed app, without ownership or extended attributes. The release check compares its extracted files with the installer payload. Only `scripts/mac-download` builds the host with `DIRECT_DOWNLOAD` and embeds the helper.

Run `Mac/Tests/window-lifecycle` from a Mac desktop session to test a normal launch, a simulated login and a silent restart. It builds a separate test app, closes and reopens its window twice, and checks that an unavailable replacement gets a 15-minute delay. It doesn’t register a login item.

To test a published update, use a separate Mac account without a link or another copy of dataline. Build and check a signed download from the same source with a lower version. Open that installer, close the dataline window, and keep another app in front. While in a native Zoom meeting, check that the version in Finder and the process in Activity Monitor stay the same. Leave the meeting. After the quiet period, check that the version matches the release, only one dataline remains, and no window appeared. The Core tests cover muted audio, lost observations, and the last report save. The Installer tests cover rejected releases, bad archives, and a failed relaunch.

The version is the next patch after the highest `v` tag, or `VERSION` when that is higher. A commit that lacks the newest release's commit can't be released. If a workflow file changes on `main` while a release runs, GitHub refuses that release and nothing is published; start the workflow by hand on `main`.

A signed build reads `devid.p12` and `devid.p12.password` from `DATALINE_SIGNING_DIR`, and `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH`. In CI they come from the `download` environment, which only `main` can use: `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `ASC_KEY_P8`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. The Developer ID certificate expires on 20 December 2027. Apps signed before then keep working.

A debug build of the `InstallDataline` scheme takes `-show <problem>`, with a case of `Problem` such as `noSpace`, and `-applications <folder> <folder>` to use other folders than the two Applications folders.

## TestFlight

Every push to `main` that changes an app, and a scheduled run on the 1st and 15th of each month, builds both apps, signs them for the App Store and uploads them to TestFlight as App Store Connect app "dataline - Network Connectivity". The iPhone build and the Mac build share the bundle ID `com.scowalt.dataline`. `VERSION` holds the version number; the build number is the workflow run.

One-time setup, with an App Store Connect team API key (App Manager role) in `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH`:

1. `scripts/appstore ids` registers the App ID `com.scowalt.dataline`.
2. In App Store Connect, create the app with that bundle ID for iOS and macOS, and add yourself to an internal testing group.
3. `scripts/appstore mac` adds macOS to the app record if it's missing.
4. `scripts/appstore signing` writes the Apple Distribution and Mac Installer certificates and the two App Store profiles to `~/.config/dataline/signing`. It reuses a certificate whose key is already there.
5. `scripts/appstore secrets` stores the key, certificates and profiles in the `testflight` environment, which only `main` can use.

`scripts/appstore renew` repeats steps 4 and 5 when a certificate is within 30 days of expiring or a profile has changed, and prints nothing otherwise. A monthly bb automation on beegent, "dataline: renew App Store signing" in the dataline project, runs it from `origin/main` on the 3rd at 9:47 New York time and sends a push notification when it renews or fails.

## Call reports

The server for shared call reports is a Cloudflare Worker in `worker/`, at `dataline.scowalt.com`. It takes reports from a linked Mac, shows Scott which part of the path caused each drop, and alerts him about calls with trouble and Macs that stop checking in.

| Path | Who | What |
| --- | --- | --- |
| `/` | Scott | Last contact with each linked Mac, drops by cause, every call, and what to have them do |
| `/calls/<id>` | Scott | One call: the cause, the chain with the break, steps, drops and measurements. Opening it clears the alert. |
| `/links` | Scott | Make a join link, stop sharing, delete a device and its reports |
| `/join/<code>` | Public | The setup page: download dataline, open the installer, then connect it with `dataline://link?code=<code>`, and what gets shared. A phone or tablet is told to open it on the Mac. Loading it doesn't use the code. |
| `/v1/*` | Device token | The API below |
| `/health` | Public | `{"ok":true,"version":"<Worker version ID>"}` |

`DOWNLOAD_URL` in `worker/wrangler.jsonc` turns on the Download button in step 1 of the setup page. It must be exactly `https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip`, the newest release's installer. While it is empty or anything else, step 1 says dataline isn't ready to install. A change takes effect at the next deploy.

Scott's pages sit behind Cloudflare Access, and the Worker checks the Access token's signature, audience, issuer and expiry itself. With `ACCESS_ISSUER` or `ACCESS_AUD` empty it refuses them.

### API

| Request | Body | Success | Errors |
| --- | --- | --- | --- |
| `POST /v1/link` | `{"code":"..."}` | 200 `{"token":"...","sharingWith":"Scott"}` | 404 for a used, expired or unknown code |
| `PUT /v1/calls/<uuid>` | A report | 204 | 400 unreadable, 401 sharing ended, 404 another device's call, 413 over 256 KB |
| `POST /v1/checkin` | `{"appVersion":"..."}` | 204 | 400, 401 |
| `POST /v1/native-errors` | `{"code":"outbox_decode","platform":"macos","build":"0.2.2"}` | 204 | 400, 401, 413, 429, 503 |
| `DELETE /v1/device` | | 204, and the token stops working | 401 |

The error route is public so a linked Mac can reach it off the home network. It requires that Mac's active bearer token. Scott can revoke one Mac on `/links` without affecting any other Mac. The route can only submit a fixed error type (`outbox_read`, `outbox_decode` or `outbox_write`) with `macos` and the app's numeric or dotted build number. It accepts at most 256 bytes and limits each Mac to three valid reports per minute per Worker instance. It doesn't read or write calls, count as a check-in or store errors in D1. The Worker sends a handled exception to PostHog without the token, device ID or request details.

A report has `schemaVersion` 1, `app`, `appVersion`, `startedAt`, `endedAt` (null while the call is open), `timeZone`, `link` (`wifi`, `wired`, `other`), `vpn`, `provider` (`name`, `asn`, or null), `legs` and `incidents`. `worker/tests/worker/support/reports.ts` builds complete ones. A leg is `router`, `homeBox`, `ispEdge` or `internet`, with `address` and `answeredWhenHealthy`. An incident has `startedAt`, `endedAt`, `kind` (`outage`, `degraded`), `culprit`, `link`, `linkLost`, `during`, `after`, `series` and `traces`. `linkLost` is true when the Mac had no Wi‑Fi or cable connection at all at the point the culprit was judged, false when it stayed connected, and null or absent when unknown. An incident's `link` takes the same values as the call's: the connection in use when the culprit was judged, or the last one before it was lost. Null or absent means the call's `link`. `culprit.kind` is `wifi`, `wifiOrRouter`, `router`, `modemOrLine` (with `homeBoxAnswered`), `isp` or `undetermined` (with `reason`: `noHealthyBaseline`, `routerNeverAnswered`, `ispEdgeUnknown`, `vpn`, `notEnoughEvidence`, `phoneHotspot`). A `series` row is `[seconds, signal dBm, router ms, homeBox ms, ispEdge ms, internet ms]`, at most 180 rows. A time must fall in the years 2000 to 2100 in UTC.

The report page and the overview take the meaning of each culprit and reason from `worker/src/Dataline.Worker.Core/Meaning.fs`:

- A `router` drop is read by its `link`. On `wired` with `linkLost` true or unknown it is "Cable or router", and the first step is the cable. On `wifi` it is the router, whose network vanished, and the first step is its power. On `other` it names the router without naming a cable or Wi‑Fi.
- `wifiOrRouter` means dataline couldn't tell the two apart. The steps are to restart the router, then move closer, then try a call on a cable.
- `modemOrLine`, `isp` and `undetermined` with `ispEdgeUnknown` count as trouble past the router. The overview suggests contacting the ISP from the third such drop.
- The other `undetermined` reasons say what couldn't be told, and `vpn` asks for the next call without the VPN. `phoneHotspot` means the drop started on a phone's hotspot: it never counts towards the ISP, and there's nothing to fix at home for it.

Sending the same call again replaces it, except that a report without `endedAt` never replaces a finished one. Fields outside this list are dropped. The Wi‑Fi network's name, the Mac's public address, location, meeting details, audio and video are never part of a report.

The first finished report of a call with trouble raises a P2 alert, source `dataline`, key `call:<id>`, with no name, provider or address in it. If the Worker can't raise or clear a call alert, it retries every 5 minutes.

At 09:23 UTC each day, the Worker checks for linked Macs with no contact for more than 3 days. The private overview uses the same rule. The Worker counts from the latest link, check-in, or report receipt. It uses the time the server received the report, not the time of the call. An update to the same call counts as a check-in without extending report retention. Sharing may be paused, or the Mac may be asleep or offline. The Mac sends nothing extra.

One silent P2 alert covers all such Macs, key `dataline:quiet-macs`. It links to the private overview without naming any Mac or person. The Worker asks the router to clear it when the last quiet Mac makes contact, stops sharing on the server, or is deleted. The router suppresses repeat notifications. Detection, clearing, and retries after a router error can each take until the next daily check.

The same daily cron deletes reports 180 days after they first arrived and expired join codes, then sends the heartbeat `dataline/upkeep`. D1's Time Travel can keep a deleted report for up to 30 more days, which the join page says.

### Build and test

```bash
cd worker
dotnet tool restore
dotnet restore Dataline.Worker.slnx --locked-mode
dotnet test Dataline.Worker.slnx
bun install --frozen-lockfile --ignore-scripts
bun run build && bun run test
```

The Bun tests run the compiled Worker in `wrangler dev` with a local D1 and a fake alerts router. `wrangler dev` needs Node, which `.mise.toml` pins.

### Deploy

A merge to `main` that changes `worker/` or `.woodpecker/` deploys the Worker. To redeploy without a change, start the pipeline by hand on `main`. `.woodpecker/deploy.yaml` tests the Worker, then `worker/scripts/deploy.ts`, run from a fresh clone, does this:

1. Notes the live version. If no single version has all the traffic, it stops.
2. Applies the D1 migrations.
3. Uploads the new version and gives it all the traffic.
4. Checks `https://dataline.scowalt.com` on new connections until five checks in a row pass: `/health` reports the new version and the overview page refuses a signed-out visitor. Old and new versions can both answer for a while, so one failed check only starts the count again.
5. Rolls back to the noted version and fails the pipeline if five in a row don't pass within two minutes, a signed-out visitor gets the overview page, or `wrangler versions deploy` fails. It leaves alone a version that another deploy made live in the meantime.

Each `wrangler` command is stopped after three minutes. Deploys run one at a time, in the order their pipelines were created.

A migration is applied before the new version is live, and a rollback doesn't undo it. Every migration must therefore work with the previous version too: add a table or column in one deploy, and drop or rename one only after the version that used it is gone.

### What the pipeline doesn't manage

- Mission Control's OpenTofu holds the D1 database `dataline` and the Cloudflare Access applications: one that lets in only Scott, and bypasses for `/v1/*`, `/join/*` and `/health`. `database_id` and `ACCESS_AUD` in `worker/wrangler.jsonc` name them.
- The custom domain and the two cron triggers. After changing `routes` or `triggers` in `worker/wrangler.jsonc`, run `wrangler deploy` from `worker/` by hand, after a build, with an account-wide token.
- The Worker secrets: `ALERTS_TOKEN`, the token of the alerts router source `dataline`, and `ERROR_TRACKING_HOST` and `ERROR_TRACKING_KEY` for PostHog project 308110. Without the last two, error reporting is off.
- The pipeline's token, the Woodpecker secret `cloudflare_api_token`: `dataline-deploy (woodpecker)`, with Individual Workers Editor on the `dataline` Worker and D1 Write.

## Known limits

- The network name shows as "Wi‑Fi" until you tap "Show network name" and allow Location access, which iOS and macOS require before they reveal it. On iPhone it also needs the Access Wi‑Fi Information entitlement, which only App Store signing adds, so simulator builds always show "Wi‑Fi".
- iOS gives apps no Wi‑Fi signal strength.
- macOS can hide menu bar icons behind the notch or in System Settings > Menu Bar. Opening dataline from Finder or TestFlight always shows its window, so it stays reachable.
- A sign‑in network that lets Cloudflare, Wikipedia or Amazon through before you sign in can still look like working internet.
- Name lookups need two of the three wildcard zones up. If two operators are down at once, dataline says website names aren't being looked up.
- The Tailscale instructions are an example. Dataline can’t tell which VPN app is active or prove that it caused the failure. It checks only the IPv4 route, and iCloud Private Relay, which isn't a tunnel interface, shows as direct.
