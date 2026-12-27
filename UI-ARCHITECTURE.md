# NovaTunnel TV 0.9.27 interface map

The interface is an ES5-compatible local webOS application. Its state machine and
controller protocol remain compatible with backend 0.9.25. No controller, root
service command allowlist, catalog parser, VPN routing or binaries were changed.

| Screen | User action | Underlying action/state |
|---|---|---|
| Home | Connect / stop / retry | Explicit start-long or start-protected, stop, status; no automatic different-country fallback |
| Home | Location | Open server hub; actual connection state controls whether selections are enabled |
| Home | Install / update | Contextual setup-bundled / upgrade-bundled only when required |
| Countries | Choose WARP or country; favorites | Local selected profile + favorites; ranked auto-selection at connection |
| Countries | Refresh | Explicit refresh-list / refresh-live where supported; optional daily refresh is a genuine external network choice |
| Country details | Test / select / favorite / hide unavailable | Existing health/scan commands; filters are local and do not delete catalog |
| Saved servers | Choose automatic or specific; check; favorite; delete | Existing personal list and scan; local favorites; per-entry delete requires two presses |
| Import | Manual links, HTTPS subscription, clear | Existing personal-import / subscription-request / personal-clear; replacement or clear requires confirmation; subscription only over a verified compatible VPN |
| Discovery | Load cache, search, country and status filter, sort, check, add | Existing discovery-list/search/scan/add commands, with a separate visible list and feedback; no auto scan or add |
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
functions. Root grants and route protection must not become implicit. No new
external tests or calls are introduced by automatic traffic monitoring.

CI uses a mock Luna service to cover view navigation, import/replace safety,
controller command gates, status, focus, server discovery and layout at
960x540, 1280x720, 1920x1080. Real TV hardware and firmware remain unverified.
