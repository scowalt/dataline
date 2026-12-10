# Working name: "Is It Me?" — feature spec v0 (iPhone, iPad, Mac)

## One sentence
Open the app and in under 5 seconds know whether your internet works, where it breaks if it doesn't, and the one thing to try next.

## Who it's for
Anyone on a phone or laptop: at home, in a café, a hotel, an airport. Not network admins. No LAN scanner, port scanner, WHOIS (PingKit, NetJolt and WiFiman already cover those).

## 1. The check ladder (runs on open, on network change, and on pull-to-refresh)
Each step runs only if the one before it passed. The first failure is the verdict.

| # | Step | Passes when | iPhone source | Mac source |
|---|------|-------------|---------------|------------|
| 1 | Connected | An interface is up with an IP | NWPathMonitor | NWPathMonitor |
| 2 | Wi‑Fi / cable | Joined a network; on Mac, signal above -75 dBm | NEHotspotNetwork.fetchCurrent (name only; needs Location). iOS gives no signal strength | CoreWLAN: RSSI, noise, channel, link rate |
| 3 | Router | Default gateway answers ping | Gateway from the routing table, ICMP over a datagram socket | same |
| 4 | Login page | Apple, Google, Microsoft, Firefox and Ubuntu check URLs return their expected body. With a secure website failing, one redirect or two wrong bodies mean a login page | URLSession, no cache, no proxy | same |
| 5 | DNS | Resolves a fresh random name under a domain we own, on the system resolver and on 1.1.1.1 | dnssd / Network.framework | same |
| 6 | Internet | HTTPS to 3 hosts on different networks | URLSession | same |
| 7 | Quality | See section 3 | | |

## 2. Verdicts and what to try
One verdict, in plain words, plus a short ordered list of fixes. Each fix is a button when the OS lets the app do it, otherwise one line telling you where to tap.

| Verdict | Shown as | Fixes, in order |
|---|---|---|
| Wi‑Fi is off / no network | "You're not connected to anything" | Open Wi‑Fi settings |
| Weak signal (Mac only) | "Your Wi‑Fi signal is weak" | Move closer; switch to 5 GHz network if one exists |
| Router not answering | "Your Wi‑Fi works but the router isn't answering" | Forget and rejoin; restart the router (home only) |
| **Login page needed** | "This Wi‑Fi wants you to sign in" | **Open sign‑in page** (primary button); turn off VPN / iCloud Private Relay; turn off Private Wi‑Fi Address for this network; forget and rejoin |
| DNS broken | "Websites' names aren't resolving" | Turn off VPN / Private Relay / custom DNS profile; on Mac, Flush DNS (admin) |
| Internet down past router | "Your router is fine; the internet provider isn't" | Check your provider's outage page; restart the modem |
| Slow / laggy | "Working, but slow for video calls" | Move closer; pause big downloads; try 5 GHz |
| All good | "Your internet is working" | none |

Each verdict has a Copy report button (plain text with the ladder results and timestamps) for an ISP or IT ticket.

## 3. Quality numbers (shown when the ladder passes)
Each number gets a (?) tooltip that says what it is and where it comes from.

- Latency to router and to the internet (ms, median of 10 pings)
- Jitter (ms, mean absolute difference between consecutive pings)
- Packet loss (%, of 20 pings)
- Responsiveness under load (RPM, Apple's measure; Mac can call `networkQuality`, iPhone needs our own test against Apple's public config — verify in prototype)
- Download / upload (Mbps; only when the user taps Speed test, to save mobile data)

A one-line plain read: "Good for video calls", "OK for browsing, choppy for calls", etc. Thresholds from Apple's RPM bands and ITU G.114 (150 ms one‑way for calls).

## 4. The sign‑in button (the headline feature)
Lesson from testing NetJolt and Keepresso on minith (2 Dec): opening Apple's Captive Network Assistant did nothing when macOS hadn't flagged the network itself; opening the portal URL directly always worked.

1. Follow the redirect from our own check URL and remember the portal URL.
2. iPhone: open it in an in‑app Safari view (SFSafariViewController). Mac: open it in the default browser.
3. If no redirect was seen (some portals block silently), open `http://neverssl.com`. Portals can let Apple's own check page through, so it isn't a fallback.
4. When the sheet closes or the app returns to the foreground, re-run the ladder and show the result.

## 5. Surfaces
- iPhone / iPad: one screen (layout to pick: A, B or C), Speed test sheet, History list.
- Mac: menu bar icon showing state (check, warning, cross), click opens the same panel.
- Widgets (iPhone home/lock, Mac desktop): state icon + verdict line.
- Notification (opt-in): "This Wi‑Fi wants you to sign in" when joining a network with a login page.

## 6. History
Each run saves: time, network name, verdict, the numbers. Local only (SwiftData), no account, no analytics.

## 7. Out of scope for v1
LAN device scan, Wi‑Fi channel analyzer, VPN, router admin, Android, Windows.

## Open questions
- Name.
- Price: free, or one-time unlock for history and widgets.
- Whether iPhone gets a responsiveness (RPM) test in v1.
