## 0.7.4 — experimental Wi-Fi support

LAN or Wi-Fi (ethN/wlanN) with one IPv4 default gateway. Disconnect unused network if two defaults exist. Install over existing IPK and update components while disconnected. Wi-Fi/ARMv7 physical validation pending. No kill switch; network switching may temporarily expose direct traffic.

# NovaTunnel TV — 0.6.5 Alpha installation

Experimental client for an already rooted ARM64 LG webOS TV with Ethernet, /dev/net/tun and a functioning root Homebrew Channel service. Earlier components were tested on LG C5 only. Never overwrite system partitions. IPv6, local DNS and more-specific routes may bypass the tunnel; no kill switch. Public VLESS relays are untrusted. Do not use for sensitive traffic.

## Install
1. Download NovaTunnel-TV-0.6.5-install.zip from Releases and extract on a trusted phone/computer. Verify SHA256SUMS with sha256sum -c SHA256SUMS.
2. Stop any previous NovaTunnel session, confirm OFF, and close its UI. Do not start it during installation.
3. In the extracted directory, run: ssh root@TV_IP 'umask 077; mkdir -p /tmp/nova-install' and scp -O ./* root@TV_IP:/tmp/nova-install/ (replace TV_IP with your own TV address).
4. Connect via ssh root@TV_IP. Use SSH keys rather than a default password; never expose SSH to the Internet.
5. Run cd /tmp/nova-install && sh install.sh --check. If preflight succeeds, run sh install.sh --install.
6. Once the installation service reports state installed, press Ctrl+C. Open the app; the public catalog loads automatically when missing. Choose a country and press Connect. The session has no time limit; connection status updates automatically.
7. For updates repeat with the new package while stopped. No in-app privileged self-update.

The script downloads pinned Xray, Aether and Hev binaries from upstream HTTPS releases and checks SHA256. It creates a private per-device WARP identity if missing, preserves existing identity and catalog, and backs up prior executables. Allow at least 200 MB free space. Do not share aether-masque.toml or logs containing credentials. A fresh-TV install is not yet hardware-tested; if any check fails stop and report the sanitized error. If network routes fail to restore, stop the VPN and reboot if needed.

## Upstream projects
- WayOut: https://github.com/justVisiting992/WayOut (design inspiration / Android project)
- Xray: https://github.com/XTLS/Xray-core
- Aether: https://github.com/patterniha/Aether
- Hev: https://github.com/heiher/hev-socks5-tunnel
- Public catalog: https://github.com/justVisiting992/xray-Config-Collector

The package does not redistribute those upstream executable binaries or anyone's private WARP identity. Their respective licenses apply.

Upgrade from 0.5.3 requires the new controller.sh and catalog-tool with the IPK. Country health scanning runs only offline, up to 20 candidates per batch. HTTPS latency is not throughput. Failed entries can be pruned after explicit confirmation; results expire in 24 hours.

0.6.5: automatic recovery is limited to three attempts; manual Disconnect cancels recovery. The selected country is preserved. No kill switch: traffic may bypass VPN during recovery. Upgrade the controller and catalog-tool together with the IPK.

For existing installations, stop VPN, update IPK via Homebrew and press Update components in NovaTunnel TV. Matching modules are bundled. Fresh TV installation still needs the separate installer. The in-app upgrade has not been hardware-tested.

0.6.5: two independent sessions and three HTTPS endpoints, conservative reference-path validation before pruning, uncertain status, reliability-first ranking and median latency. Legacy health data is retained but ignored; rescan with the new method.

0.6.5: select a server row while disconnected, then Connect. Recovery retries the same selected relay; no silent fallback. Use Automatic selection to restore ranking. Switching countries clears the manual choice.

## Fresh installation via Homebrew (0.6.5)
On an already rooted ARM64 LG TV with Ethernet, TUN and a working root Homebrew service, add https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew/apps.json, install NovaTunnel TV, launch it and press Install VPN. Internet access and at least 200 MB free space are required. The installer downloads pinned upstream cores, verifies SHA256 and registers a local WARP identity. Existing installations use Update components instead; keys are preserved. Fresh-TV setup is not yet hardware-tested. Do not remove working credentials just to test it. Interrupted or partial installations may need manual recovery. The SSH installation above remains a fallback.

0.7.0: update via Homebrew and press Update components while disconnected. Tools offers a 5 MB HTTPS download measurement, TUN traffic, app shortcuts and opt-in automation on app opening. Relay favorites, manual speed sorting, seven-day scan history and failure reasons are available. No boot autostart, Wi-Fi, per-app routing, kill switch or DNS/IPv6 enforcement.

0.7.1: update in Homebrew and update components while disconnected. Settings offers quick (2 streams, 5 MB total) and full (4 streams, 20 MB total) HTTPS measurement. Speed and TUN traffic are separate; SOCKS measurements do not count as TUN traffic.

0.7.2: the Homebrew IPK detects ARM64 or ARMv7 and selects matching checksum-pinned cores and helper. ARMv7 is experimental; old webOS firmware, Ethernet, TUN, root service and system utilities must be compatible. The SSH fallback remains ARM64-only. Report the exact setup error and TV model if installation fails.

## 0.7.3: low-space installer
The fixed 200 MiB requirement is replaced with architecture-specific measured peak space plus a 32 MiB reserve and 4 MiB setup margin. Archives are deleted immediately after extraction. Errors show available and required MiB; catalog downloads/output are bounded by available space. The installation partition is unchanged; old TV compatibility still requires hardware testing.
