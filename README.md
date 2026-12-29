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

Experimental VPN client for already rooted LG webOS TVs with a working Homebrew root service and TUN. Based on 0.9.1 plus public LAN/Wi-Fi route fixes. No user WARP identity or personal subscription is included.

Install/update through the custom feed:
https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew/apps.json

- WARP-only or a chosen country/personal pool; the first verified candidate from the ranked shortlist is selected automatically, not a guaranteed fastest relay.
- Xray 26.12.22, Aether 2.5.4 and HEV 2.21.0; architecture-specific ARM64/experimental ARMv7.
- One mixed country scan: HTTPS reachability and country/IP proof, sequential time-limited download, retry only ambiguous candidates, non-destructive hiding. A healthy first pass uses one core launch. Throughput excludes time to first byte; at most 4 seconds total and 10 MB per candidate. Short/failed measurements may be unavailable.
- Bundled public seed, cached catalog, optional daily refresh and one-shot HTTPS personal subscription import through verified WARP.
- Three settings sections, automatic local traffic measurements, diagnostics, UI-only reset, and backups on bundled updates.
- Single physical IPv4 default over ethN/wlanN, checked at startup and during connection. Bounded reconnect on network change and WARP gateway/port fallback including initial registration.

Wi-Fi and ARMv7 are experimental; no guarantee of compatibility with all webOS firmware. Single unambiguous IPv4 gateway required. No full kill switch or general DNS/IPv6 enforcement, split tunneling or seamless roaming. Direct traffic may occur during reconnection. Public relays are untrusted. Stop can release an abandoned legacy session after confirming that no tunnel, routes or associated processes remain. This can unlock component upgrades without SSH after reboot. If routes or processes remain, recovery refuses to modify them. Real-TV validation remains necessary.

Read INSTALL-RU.md or INSTALL-EN.md. Do not use the legacy SSH backend installer. Existing identities are preserved on normal upgrades. Third-party notices and corresponding source links are in licenses-tv and the IPK backend.

0.9.5: explicit modal offsets for legacy webOS; component upgrade stages only changed checksum-pinned files, preserves old binaries with hard links on the same filesystem and keeps independent catalog snapshots. Upgrade errors report the specific failure without dumping shell source. Hardware compatibility still requires testing.

0.9.6: choose buttons or Magic Remote pointer at each fresh launch. Switch via the main header or Connection settings; switching never restarts VPN. The compatible network backend remains 0.9.5, so an installed 0.9.5 backend does not need another component upgrade.

0.9.7: live inbound/outbound TUN throughput on the dashboard, computed from cumulative byte deltas and elapsed time (about 2 seconds, 10 seconds in economy mode). No active downloads. Pauses when dashboard/performance view is hidden; last manual speed test is shown separately. Backend 0.9.5 retained.

0.9.8: optional live traffic display (on by default), switch in Performance settings, preference saved. Samples ~500 ms normally, ~2 s in economy mode, light smoothing, no invented idle activity. Disabled means no automatic traffic polls; manual speed tests remain available. Backend 0.9.5 retained.

0.9.9: lower-overhead shell traffic readings, adaptive foreground sampling according to bridge latency (500–2000 ms), reduced UI-only polling when hidden, streaming catalog decoding/list/manual selection. VPN watchdog and data-plane settings unchanged. Update bundled backend to 0.9.9 while disconnected. Hardware performance gains still need measurement.

0.9.10: automatic independent bit/s, kbit/s and Mbit/s display for live traffic, including small nonzero values; zero is distinct from missing data. No synthetic traffic. Backend 0.9.9 retained.

0.9.11: automatic, session-scoped TV power-event subscription; explicit shutdown/standby requests invoke the existing stop path, no change to ordinary background playback or screen-only blanking. Close NovaTunnel only after successful cleanup. No new boot hooks or power-state changes. Unsupported or denied Luna events do not stop the VPN. Physical TV and Quick Start+ testing still required. Backend 0.9.11 required.

0.9.12: select a country and connect without opening the server list. Ranked batches of up to six candidates per connection attempt, up to four attempts; same-country recovery, no automatic fallback to another country or WARP-only. Personal pool remains explicit. Optional manual server list in diagnostics; selecting a country clears any old pin. No standby Xray probes during healthy playback. Backend 0.9.12 required.

0.9.13: dedicated personal server manager, public discovery feed prepared from allowlisted public sources by GitHub at build time and scheduled daily, strict link parsing on TV, cached fallback, add selected entries without replacing the personal list. Offline-only sequential personal checks once per fresh launch, deferred while connected, no throughput tests, normal connect cancels a running check. Last known results shown with timestamps; no automatic deletion. Backend 0.9.13 required. Public relays are untrusted.

0.9.14: country selector has two tabs (application catalog, personal servers and search). Personal manager moved out of settings, with a shortcut retained there. Save selected search results, choose a saved server or automatic personal pool, and delete an individual saved profile with confirmation. Atomic removal preserves other profiles and the public catalog. Offline-only modifications. Backend 0.9.14 required.

0.9.15: country filter and grouped discovery results, working-only filter, latency and local scan-history ranking; scan selected discovery country before saving without throughput tests. Seven allowlisted public sources (including four upstream-tested feeds), hourly refresh, interleaved deduplication and bounded catalog. Upstream tests are not NovaTunnel/WARP verification; local scan remains authoritative. Retry the webOS service on resume/timeout without restarting the tunnel; no unverified connection claims. Update components offline.

0.9.16: one comprehensive sequential scan: Cloudflare validates exit IP/country, Google and Mozilla validate HTTPS, Microsoft is a single fallback for a failed provider. Green requires a full consistent round; conflicting results stay partial. Logical checks (3 or 6) exclude fallback requests as separate slots. Discovery, saved and diagnostic rows expose failure reasons; local/config/reference failures do not count against historical relay reliability. Selection failures are recorded only after a different exit proves the full TUN, without inventing latency. Existing cached results retain their old interpretation until rescanned. Update components while disconnected.
