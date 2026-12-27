#!/bin/sh
# Run only on a compatible, already rooted LG webOS TV, from the extracted release directory.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
BASE=/var/lib/novatunnel-tv
IPK=com.novatunnel.tv_0.7.4_all.ipk
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "Run on the rooted TV via SSH"
[ "$(uname -m)" = aarch64 ] || die "SSH fallback supports ARM64 only; use Homebrew setup for ARMv7"
[ -c /dev/net/tun ] || die "TUN device missing"
for cmd in ip curl sha256sum tar unzip nohup luna-send-pub mktemp awk; do
  command -v "$cmd" >/dev/null || die "Missing tool: $cmd"
done
# Accept a single unambiguous IPv4 default via a physical LAN/Wi-Fi device.
network_path() {
  ip -4 route show default | awk '
    $1=="default" {
      n++; g=""; d=""; bad=0; gc=0; dc=0
      for(i=2;i<=NF;i++){
        if($i=="via"){gc++;g=$(i+1)}
        if($i=="dev"){dc++;d=$(i+1)}
        if($i=="nexthop"||$i=="linkdown"||$i=="dead")bad=1
      }
      if(gc!=1||dc!=1||bad||d!~/^(eth|wlan)[0-9]+$/)next
      if(split(g,a,".")!=4)next
      valid=1;for(i=1;i<=4;i++)if(a[i]!~/^[0-9]+$/||a[i]+0>255)valid=0
      if(valid&&a[1]+0>0&&a[1]+0<224&&a[1]+0!=127){ok++;gw=g;dev=d}
    }
    END{if(n==1&&ok==1)print gw,dev;else exit 1}'
}
NET=$(network_path) || die "Connect LAN or Wi-Fi with one IPv4 default route"
[ ! -L "$BASE" ] || die "Unsafe destination"
[ ! -e "$BASE/run" ] || die "Stop NovaTunnel and wait until OFF"
if ip link show novatvtest >/dev/null 2>&1; then die "Existing VPN interface"; fi
for route in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32; do
  [ -z "$(ip -4 route show exact "$route")" ] || die "Existing VPN route: $route"
done
cd "$(dirname "$0")"
sha256sum -c SHA256SUMS || die "Release checksum mismatch"
sh -n controller.sh
[ -s "$IPK" ] || die "Missing IPK"
[ -s catalog-tool ] || die "Missing helper"
case "$*" in
  --check) echo "Preflight OK (not a guarantee of firmware compatibility)"; exit 0;;
  --install) ;;
  *) echo "Read INSTALL-RU.md or INSTALL-EN.md. Run sh install.sh --check, then sh install.sh --install."; exit 1;;
esac
mkdir -p "$BASE"
chmod 700 "$BASE"
for f in xray aether hev controller.sh catalog-tool aether-masque.toml; do
  [ ! -L "$BASE/$f" ] && [ ! -L "$BASE/$f.new" ] || die "Unexpected symbolic link: $f"
  [ ! -e "$BASE/$f.new" ] || die "Previous incomplete installation: $f.new"
done
W=$(mktemp -d "$BASE/.install.XXXXXX")
A=""; T=""
cleanup(){ if [ -n "$A" ]; then kill "$A" 2>/dev/null || true; wait "$A" 2>/dev/null || true; fi; rm -rf "$W"; if [ -n "$T" ]; then rm -rf "$T"; fi; }
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
fetch(){ curl -4fsSL --proto '=https' --proto-redir '=https' --max-time 180 "$1" -o "$W/$2"; printf '%s  %s\n' "$3" "$W/$2" | sha256sum -c -; }
echo "Downloading pinned upstream components (no bundled credentials)"
fetch 'https://github.com/XTLS/Xray-core/releases/download/v26.10.31/Xray-linux-arm64-v8a.zip' xray.zip 1811c8f1da0c3b6dc707ebaf1c8390e987ba39859a8f0a7aadd8526157f2ec8d
unzip -o "$W/xray.zip" xray -d "$W"
fetch 'https://github.com/patterniha/Aether/releases/download/v2.5.4/aether-linux-aarch64-musl.tar.gz' aether.tar.gz be6e8499dcf649f53120cb979efcdcb4712e859d17b037809e89b8c7d3e0215e
tar -xzf "$W/aether.tar.gz" -C "$W" aether
fetch 'https://github.com/heiher/hev-socks5-tunnel/releases/download/2.21.0/hev-socks5-tunnel-linux-arm64' hev 06d08f6f9f14a7531b929a80db46e7157c7fbf71ea633bee7c6e2592b0af69ca
chmod 700 "$W/xray" "$W/aether" "$W/hev"
"$W/xray" version
"$W/aether" --version
if [ ! -s "$BASE/aether-masque.toml" ]; then
  echo "Creating local WARP identity (no system routes changed)"
  if awk 'FNR>1 && $2 ~ /:071B$/ && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then die "Local port 1819 occupied"; fi
  "$W/aether" --masque --peer 162.159.198.2:500 --tls-verify --bind 127.0.0.1:1819 --masque-config "$W/aether-masque.toml" >"$W/registration.log" 2>&1 &
  A=$!
  N=0; OK=0
  while [ "$N" -lt 12 ]; do
    kill -0 "$A" 2>/dev/null || die "WARP registration stopped"
    if curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 5 https://www.cloudflare.com/cdn-cgi/trace | grep -q '^warp=on$'; then OK=1; break; fi
    N=$((N+1)); sleep 3
  done
  kill "$A" 2>/dev/null || true; wait "$A" 2>/dev/null || true; A=""
  [ "$OK" = 1 ] && [ -s "$W/aether-masque.toml" ] || die "WARP registration not verified; no identity installed"
  cp "$W/aether-masque.toml" "$BASE/aether-masque.toml"
  chmod 600 "$BASE/aether-masque.toml"
fi
[ ! -e "$BASE/run" ] || die "VPN started during install"
BACKUP=$(mktemp -d "$BASE/backup.XXXXXX")
for f in controller.sh catalog-tool xray aether hev; do
  if [ -f "$BASE/$f" ]; then cp -p "$BASE/$f" "$BACKUP/$f"; fi
done
for f in xray aether hev; do cp "$W/$f" "$BASE/$f.new"; chmod 700 "$BASE/$f.new"; done
for f in controller.sh catalog-tool; do cp "$f" "$BASE/$f.new"; chmod 700 "$BASE/$f.new"; done
for f in xray aether hev catalog-tool controller.sh; do mv "$BASE/$f.new" "$BASE/$f"; done
sh "$BASE/controller.sh" status
echo "Modules installed. Backup: $BACKUP"
T=$(mktemp -d /tmp/novatunnel-ipk.XXXXXX)
chmod 755 "$T"
cp "$IPK" "$T/app.ipk"; chmod 644 "$T/app.ipk"
echo "Installing IPK. After state installed, press Ctrl+C."
luna-send-pub -i 'luna://com.webos.appInstallService/dev/install' "{\"id\":\"com.novatunnel.tv\",\"ipkUrl\":\"$T/app.ipk\",\"subscribe\":true}"
