# NovaTunnel TV 0.4 Alpha

Experimental IPv4 client for rooted LG webOS. Uses previously installed Xray, Aether and Hev; no binary redistribution. The 0.2 WARP-only connection and TUN route were verified on LG C5. This release adds manual selection of up to 30 owner-imported VLESS exits (TCP TLS/REALITY, WebSocket TLS), not a built-in verified server list. Aether WARP remains the entry; the selected VLESS exit uses Xray sockopt.dialerProxy. Selection is locked during a session. No silent fallback.

## Import
On a trusted phone/computer, put authorized VLESS share links, one per line, in a private text file. Run `python3 scripts/import_profiles.py links.txt profiles` (output directory must be new). Importer rejects unsupported formats, keeps certificate verification enabled, and outputs a maximum of 30 numbered JSON/name pairs. Labels are author supplied, not verified countries. Review the profiles locally; never upload credentials to GitHub. Copy the directory via authenticated SSH to /var/lib/novatunnel-tv/profiles on the TV while stopped, root-owned mode 700, files 600. Refresh the list in the app. A failed connection may be acknowledged with Stop only if the temporary routes and interface are absent.

## Limits
2 or 30 minute bounded sessions, no persistent auto-start. IPv6, local DNS and more-specific routes can bypass the tunnel; not a privacy VPN or kill switch. Exit IPv4 must differ from WARP entry and match the pre-route probe; rotating exits can be rejected. Check every 30 seconds; failure restores ordinary routes on normal cleanup, not automatic reconnection. A hard crash may require a reboot or manual inspection. No arbitrary commands or network listener for GUI control. Manual exit mode and new background session behavior have not been tested on the TV. Third-party proxies must be trusted by the user.

## Installation
Install the matching IPK and controller.sh from the same CI artifact. Stop existing session and verify original routes first. Keep /var/lib/novatunnel-tv private. The already installed aether-masque.toml identity stays local. Never replace controller during active session. Use the existing authorized SSH and Homebrew Channel.
