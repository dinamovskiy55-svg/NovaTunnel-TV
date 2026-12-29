# NovaTunnel TV 0.9.37 — release

## 0.9.37: Confirm uncertain outages before reconnecting

When verification endpoints are unavailable but local processes and routes are healthy, wait 30 seconds before a second recovery decision. Resumed incoming traffic or a successful proof cancels pending recovery. Confirmed identity mismatches and local failures retain immediate handling. Physical LG testing is required.

## 0.9.36: Avoid unnecessary reconnects during buffered playback

The normal quiet window remains 35 seconds; a large receive burst after a pause extends it to 100 seconds, with a return to the normal window during sustained traffic. Before destructive recovery for unavailable identity services, recheck whether incoming traffic has resumed. Observed identity mismatch and local route/process failures retain recovery. Traffic is only a proxy for viewer activity, not direct playback-buffer telemetry. Physical LG validation remains necessary.

## 0.9.35: Traffic-aware health monitoring

After the initial exit proof, observe meaningful TUN receive traffic, local processes and routes. Defer scheduled external health probes during active receive traffic and resume due checks after a 35-second quiet window. Known identity mismatches and process/route failures retain recovery. The UI labels the last verified country instead of claiming continuously fresh identity. Traffic is not evidence that IP or country has remained unchanged. Physical TV validation required.

## 0.9.34: Playback continuity

When identity services are unavailable, independent HTTPS reachability probes check the bound TUN and explicit Xray proxy. If both succeed, preserve the current tunnel for a bounded grace period (up to two minutes from first miss), visibly unverified, without marking the exit confirmed. Mismatch, path failure or grace expiry retains normal recovery. Journal records probe reasons. Physical TV validation required.

## 0.9.33: Reliability and navigation fixes

Resumable checksum-verified first installation, safe abandoned-session checks, reliable status and event logging, strict geolocation parsing, and remote list scrolling. Physical LG hardware validation remains necessary; IPv6 and DNS may bypass the tunnel.

## 0.9.32: VPN event journal

Dedicated diagnostic journal with newest events first, UTC timestamps, and directional-key scrolling. Backend 0.9.30 remains unchanged.

## 0.9.31: internal reliability

Component replacement uses a durable journal and a checksum-verified rollback copy. After a power loss, the recovery action checks that no VPN processes/routes remain, restores the old components and retries safely. Recognizable app backups are bounded to two; unknown folders, WARP identity and personal profiles are untouched. A combined local snapshot replaces separate status and traffic queries. Worker identity uses PID, boot ID and process start ticks where available. DNS/IPv6 routing remains unchanged. Update bundled backend to 0.9.30 while disconnected.

## 0.9.29: remote Back navigation

Back closes the current screen; only the dashboard opens the exit confirmation. Closing the interface leaves an active VPN untouched. Backend 0.9.28 is required.

## 0.9.28: discovery and VPN health

Two-stage discovery: availability, independent HTTPS checks and country/IP proof, then speed measurements for up to eight confirmed candidates ranked by stability and latency. Automatic personal startup checks do not download speed test payloads; a manual check uses both stages. Wrong-country results are shown but cannot be added as the requested location until rechecked. Results refresh during scans. Active VPN monitoring every 60 seconds with 5-second retries; when Cloudflare is unavailable, the independent IPinfo fallback can only confirm the previously proven IP and country through both TUN and Xray. Mismatches cannot be overridden. Initial proof and route safeguards remain unchanged. Update bundled backend to 0.9.28 while disconnected.

## 0.9.27: rebuilt TV interface

A cohesive TV layout with separate countries, saved servers (including import/subscription), and free-server discovery screens. Country search, more direct add action and explicit confirmation before replacing personal profiles. Live throughput uses local tunnel counters automatically on visible dashboard/statistics screens; the Economy switch is retired, with previous background catalog refresh restrictions preserved. Root permission, reconnect protection and auto-connect remain explicit. Backend 0.9.25 is unchanged.

## 0.9.26: TV interface

Larger dashboard controls, collapsible route details, distinct status badges and local saved-server favorites, separate Safety tab and spatial remote navigation. Statistics remains separate. Backend 0.9.25 is unchanged; no component upgrade is needed if already installed.

## 0.9.25 update

Update the app from normal Homebrew, disconnect VPN and update bundled components. Keep the 0.9.24 IPK and backup. Experimental reconnect guard is opt-in in Diagnostics: session-scoped IPv4/IPv6 fallback blackhole routes, not a full kill switch. LAN, local DNS and specific routes may bypass. An unsupported guard refuses the protected connection; explicit stop or final error removes its routes. If cleanup cannot be verified, power-cycle the TV. Local route diagnostics do not prove DNS leak freedom. Speed measurements are cancellable, Stop has priority. CI does not validate real TV hardware.

Normal feed: https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew/apps.json
Preview feed (once published): https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew-preview/apps.json
Use only one feed for the same app ID; for rollback keep a version-specific old IPK and matching components while disconnected. The moving homebrew tag is not a version-pinned backup.

Already rooted compatible LG webOS, functioning Homebrew root service, TUN, ARM64 or experimental ARMv7 and one IPv4 gateway over ethN or wlanN required. Wi-Fi is experimental.

Add https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew/apps.json or install the verified IPK. For the ZIP run sha256sum -c SHA256SUMS. Disconnect VPN before upgrade, retain the previous IPK, and preserve the application and WARP identity. Use Install VPN on a fresh TV or Update components on an existing installation. Fresh setup requires GitHub and WARP access. Free space checks include backup requirements. Do not use the old SSH backend installer.

Test WARP-only first, then choose a country or personal pool. Automatic selection tests the ranked shortlist and uses its first country-verified working relay, not necessarily the fastest of every configuration; no cross-country fallback. Manual scans run with VPN disconnected, one profile at a time: HTTPS and country/IP verification, retries for ambiguous results, then bounded speed measurements of up to eight best candidates. Body throughput excludes time to first byte; insufficient measurements are unavailable. Sort/filter is page-local. Personal HTTPS subscriptions import once, up to 32 supported profiles.

If a worker crashes, press Stop. If processes or routes remain, power-cycle the TV and press Stop again. The new UI can release an abandoned legacy session after checking that no VPN interface, routes or processes remain. If recovery is refused, request diagnosis rather than deleting routes or credentials. Backups are under /var/lib/novatunnel-tv/backup.* and the most recent pointer is private-alpha-backup. Rollback requires matching old components and IPK; never roll back an active connection. For interrupted 0.9.30 component upgrades, use the contextual Recover components action; the updater validates the recorded backup and refuses recovery if VPN processes or routes may remain. Physical power-loss behavior still requires device testing.

No full kill switch or general DNS/IPv6 enforcement or app exclusions. Direct traffic may occur when reconnecting. Public relays are untrusted. Hardware testing is still needed for Wi-Fi and older firmware.

0.9.5: legacy webOS dialog positioning, checksum-verified incremental updates, compact upgrade errors. Existing WARP identity and catalogs are retained.

0.9.6: explicit buttons/pointer choice on every fresh launch; switch in the header or Connection settings. Backend 0.9.5 remains compatible; no repeated component update is needed.

0.9.7: live TUN download/upload throughput, approximately every 2 seconds (10 in economy mode). No synthetic traffic. Last manual speed test shown separately. Backend 0.9.5 remains compatible.

0.9.8: optional live traffic display, ~500 ms sampling (2 s economy), light smoothing. Switch under Performance; disables automatic traffic polls without disabling VPN or manual tests. Backend 0.9.5 remains compatible.

0.9.9: cheaper traffic sampling, adaptive 500–2000 ms foreground interval, reduced hidden UI polling, streaming catalog decoding. Tunnel watchdog unchanged. Stop VPN and update bundled components to 0.9.9.

0.9.10: automatic bit/s, kbit/s and Mbit/s units independently for live download and upload; zero distinct from unavailable data. Backend 0.9.9 retained.

0.9.11: automatically stop VPN on explicit TV shutdown/standby events, close NovaTunnel after successful route cleanup. Ordinary background playback and panel-only blanking do not stop VPN. Power event support varies, fast suspend may defer cleanup until wake. Update components to 0.9.11 while disconnected.

0.9.12: choose a country and connect. Bounded automatic candidate selection and same-country recovery; no automatic different-country or WARP-only fallback. Optional manual list in diagnostics. Update backend to 0.9.12 while disconnected.

0.9.13: personal server manager, separate scheduled public discovery feed, append selected entries, last check status, sequential personal startup check when offline without speed tests; connect has priority. No automatic deletion. Update backend to 0.9.13 while disconnected.

0.9.14: two tabs in the country selector, application catalog and saved/search servers. Individual confirmed deletion, optional pinned selection or automatic personal pool; manual import remains in settings. Update components to 0.9.14 while disconnected.

0.9.15: update the app via Homebrew and components while disconnected. Filter and scan discovery by country before saving, sort by country, local reliability or latency. Service recovery retries state without restarting the VPN. Upstream catalog health is not proof of local connectivity.

0.9.16: one comprehensive sequential scan: Cloudflare validates exit IP/country, Google and Mozilla validate HTTPS, Microsoft is a single fallback for a failed provider. Green requires a full consistent round; conflicting results stay partial. Logical checks (3 or 6) exclude fallback requests as separate slots. Discovery, saved and diagnostic rows expose failure reasons; local/config/reference failures do not count against historical relay reliability. Selection failures are recorded only after a different exit proves the full TUN, without inventing latency. Existing cached results retain their old interpretation until rescanned. Update components while disconnected.
