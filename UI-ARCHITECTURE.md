# NovaTunnel TV 0.9.32 interface map

The interface is an ES5-compatible local webOS application. Its state machine and
controller protocol requires backend 0.9.30. Discovery and active health checks were revised; initial VPN connection proof and routing safeguards are unchanged. The service allowlist additionally distinguishes automatic personal startup scans from manual quality scans.

| Screen | User action | Underlying action/state |
|---|---|---|
| Home | Connect / stop / retry | Explicit start-long or start-protected, stop, status; no automatic different-country fallback |
| Home | Location | Open server hub; actual connection state controls whether selections are enabled |
| Home | Install / update | Contextual setup-bundled / upgrade-bundled only when required |
| Countries | Choose WARP or country; favorites | Local selected profile + favorites; ranked auto-selection at connection |
| Countries | Refresh | Explicit refresh-list / refresh-live where supported; optional daily refresh is a genuine external network choice |
| Country details | Test / select / favorite / hide unavailable | Availability check and bounded eight-candidate quality phase; filters are local and do not delete catalog |
| Saved servers | Choose automatic or specific; check; favorite; delete | Existing personal list and scan; local favorites; per-entry delete requires two presses |
| Import | Manual links, HTTPS subscription, clear | Existing personal-import / subscription-request / personal-clear; replacement or clear requires confirmation; subscription only over a verified compatible VPN |
| Discovery | Load cache, search, country and status filter, sort, check, add | Discovery-list/search/scan/add with live read-only results; country/IP confirmation then speed of up to eight best, no auto scan or add |
| Statistics | Traffic counters, graph, duration and route, HTTPS tests | Local traffic/status; explicit speed and net-test commands |
| Settings | Controller mode, auto-connect, daily refresh | Explicit stored user preferences |
| Diagnostics | System/journal, root grant and consent, reset UI | Existing local diagnostics/history, explicit elevateService and UI-only reset |
| Protection | Opt-in reconnect guard | Explicit start-protected selected; LAN/local DNS and more-specific routes may bypass |

Retired controls: Economy, live traffic visibility switch, duplicate manual
server route, duplicate controller-mode entry, separate Settings/Servers tab.
Current throughput is sampled only while the dashboard/statistics is visible,
the VPN is confirmed, and the bridge is not busy; interval adapts to bridge
latency. Old Economy values are retired, but if Economy previously prevented
daily refresh, migration keeps daily refresh disabled until explicitly enabled.
Old root/protection/auto-connect consent and saved servers/favorites are preserved.
Manual import is kept because subscription and direct link entry are distinct
functions. Root grants and route protection must not become implicit. No external tests or calls are introduced by automatic traffic counter monitoring. Active VPN proof retries through IPinfo only if the Cloudflare probe is unavailable and both TUN and Xray report the previously proven IP and country. IPinfo legacy is rate-limited (https://support.ipinfo.io/hc/en-us/articles/30792479436562).

CI uses a mock Luna service to cover view navigation, import/replace safety,
controller command gates, status, focus, server discovery and layout at
960x540, 1280x720, 1920x1080. Real TV hardware and firmware remain unverified.

Back handling follows LG's single-page guidance: appinfo disableBackHistoryAPI=true, key 461 closes only the topmost view, and only the dashboard opens an explicit exit confirmation. Closing the UI does not stop the VPN. https://webostv.developer.lge.com/develop/guides/back-button

0.9.30 uses a combined read-only snapshot for status and traffic. The updater writes a durable recovery journal before replacing any file, retains two recognizable rollback generations, verifies hashes before restoring, and refuses recovery if VPN processes/routes may still exist. WARP identity and current personal/catalog data are never overwritten by component recovery.

0.9.32 adds a dedicated journal panel with newest events first and explicit arrow-key scrolling. Back closes the journal to Diagnostics; no backend changes.
