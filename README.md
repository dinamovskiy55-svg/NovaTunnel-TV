# NovaTunnel TV 0.3 Alpha
Experimental WARP client for a rooted LG webOS TV. The Android app is a separate project. This alpha uses independent shell control and the separately installed upstream Linux ARM64 executables; it does not redistribute those binaries or WARP identities.
 
## Scope
- Tested hardware prerequisites on LG C5: ARM64, TUN, IPv4 routes, Xray 26.10.31, Aether 2.5.4, Hev 2.21.0.
- GUI calls Homebrew Channel exec with only fixed start/start-long/stop/status commands. GUI-to-root service access and initial IPv4 WARP connection confirmed on the LG C5 in 0.2.
- A 120-second or 1800-second IPv4 WARP trial starts after explicit user action and successful route/HTTPS proof. It keeps existing default and LAN routes and adds two temporary /1 routes and an exception for the fixed WARP peer. A normal stop or detected failure removes only routes added by the controller. Checks HTTPS WARP proof every 30 seconds; stops on proof failure instead of silently reconnecting. The 30-minute mode has not yet been tested on hardware. No auto-start or reboot hooks.
- IPv6, local DNS, more-specific routes and possibly already-open connections can bypass this trial. **Not a privacy VPN or kill switch.** Only WARP, no exit-country selection. A hard crash or SIGKILL can prevent cleanup; reboot restores normal nonpersistent kernel routes. Do not start another session if cleanup is uncertain.
 
## Prepare on TV through authorized SSH
Use the already verified binaries from /media/internal/novatunnel-test and the identity at $HOME/.nova-warp/aether-masque.toml. Review controller.sh at a pinned commit before copying it into /var/lib/novatunnel-tv. Keep the directory mode 700 and identity mode 600, executables root-owned and executable. Never upload the identity, logs or credentials. Do not overwrite an existing controller directory during a running session.
 
The app uses /bin/sh /var/lib/novatunnel-tv/controller.sh status (or start/stop). Test status from SSH and then from the app. If Homebrew denies exec, keep using SSH; do not broaden service permissions blindly.
 
## Build
GitHub Actions generates icons, checks syntax, packages with LG ares-package and uploads an IPK. Install it with an existing authorized webOS IPK installation method.
