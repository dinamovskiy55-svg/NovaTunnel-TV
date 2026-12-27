#!/bin/sh
# Fixed, checksum-pinned first installation. Invoked only by an explicit UI action.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
TX="$BASE/.setup-transaction"
FILES="xray aether hev catalog-tool controller.sh aether-masque.toml seed.json"
die(){ REASON="$*"; exit 1; }
early(){ printf 'SETUP_ERROR: %s\n' "$*"; exit 0; }

# A PID by itself is not a process identity. Linux start ticks plus boot ID
# make reuse after a crash/reboot distinguishable without killing anything.
proc_identity() (
  P="$1"
  case "$P" in ''|*[!0-9]*) exit 1;; esac
  [ "$P" -gt 1 ] 2>/dev/null || exit 1
  B=""; read -r B < /proc/sys/kernel/random/boot_id 2>/dev/null || exit 1
  case "$B" in *[!0-9a-fA-F-]*) exit 1;; esac
  [ "${#B}" = 36 ] || exit 1
  T=$(awk '{sub(/^.*\) /,""); if(NF>=20&&$20~/^[0-9]+$/)print $20}' "/proc/$P/stat" 2>/dev/null) || exit 1
  case "$T" in ''|*[!0-9]*) exit 1;; esac
  printf '%s %s %s\n' "$P" "$B" "$T"
)
write_run_identity() {
  printf '%s\n' "$$" > "$RUN/pid" || return 1
  # Some legacy firmware may not expose boot_id. Keep the legacy pid path
  # rather than making an otherwise supported TV fail to connect.
  IDENTITY=$(proc_identity "$$") || return 0
  printf '%s\n' "$IDENTITY" > "$RUN/owner.tmp" && mv "$RUN/owner.tmp" "$RUN/owner" || return 1
}
# 0 = recorded owner differs (abandoned), 1 = match/legacy, 2 = invalid.
# A malformed identity is never treated as proof of abandonment.
owner_changed() (
  [ -e "$RUN/owner" ] || [ -L "$RUN/owner" ] || exit 1
  [ -f "$RUN/owner" ] && [ ! -L "$RUN/owner" ] || exit 2
  read -r IP IB IT EXTRA < "$RUN/owner" || exit 2
  [ -z "$EXTRA" ] && [ "$IP" = "$1" ] || exit 2
  case "$IB" in *[!0-9a-fA-F-]*) exit 2;; esac
  [ "${#IB}" = 36 ] || exit 2
  case "$IT" in ''|*[!0-9]*) exit 2;; esac
  CURRENT=$(proc_identity "$1") || exit 2
  [ "$CURRENT" != "$IP $IB $IT" ]
)
# PREFLIGHT
[ "$(id -u)" = 0 ] || early "Homebrew root service required"
case "$(uname -m)" in
  aarch64) ARCH=arm64; HELPER=catalog-tool; HELPER_SHA='@CATALOG_SHA@';;
  armv7l|armv7) ARCH=armv7; HELPER=catalog-tool-armv7; HELPER_SHA='@CATALOG_ARM_SHA@';;
  *) ARCH=unsupported;;
esac
[ "$ARCH" != unsupported ] || early "Unsupported CPU: $(uname -m)"
[ -c /dev/net/tun ] || early "TUN device missing"
for cmd in ip curl sha256sum tar unzip nohup mktemp awk stat df; do command -v "$cmd" >/dev/null || early "Missing tool: $cmd"; done
[ ! -L "$BASE" ] || early "Unsafe installation directory"
if [ ! -e "$BASE" ]; then mkdir -m 700 "$BASE" || early "Cannot create directory"; fi
[ -d "$BASE" ] && [ "$(stat -c '%u:%a' "$BASE")" = 0:700 ] || early "Unsafe directory owner or permissions"
for f in $FILES setup-error last-state; do [ ! -L "$BASE/$f" ] || early "Unexpected symbolic link"; done
# Never overwrite any existing component or identity during first installation.
[ ! -L "$TX" ] || early "Unsafe setup transaction"
if [ ! -f "$TX" ]; then
  for f in $FILES; do [ ! -e "$BASE/$f" ] || early "Existing or partial installation; use component update or recovery"; done
fi
mkdir "$RUN" 2>/dev/null || early "Another operation is active"
# DETACHED WORKER
case "$(uname -m)" in
  aarch64) ARCH=arm64; HELPER=catalog-tool; HELPER_SHA='@CATALOG_SHA@';;
  armv7l|armv7) ARCH=armv7; HELPER=catalog-tool-armv7; HELPER_SHA='@CATALOG_ARM_SHA@';;
  *) ARCH=unsupported;;
esac
W=""; OWN_STAGE=0; A=""; COMMITTING=0; SUCCESS=0; REASON="Installation interrupted"
cleanup(){
  trap - EXIT INT TERM HUP
  if [ -n "$A" ]; then kill "$A" 2>/dev/null || true; wait "$A" 2>/dev/null || true; fi
  if [ "$SUCCESS" = 1 ]; then
    rm -f "$TX"
    if [ -n "$W" ]; then rm -rf "$W"; fi
  elif [ "$OWN_STAGE" = 1 ] && [ -n "$W" ] && [ ! -f "$W/manifest" ] && [ "$COMMITTING" = 0 ]; then
    # No component was published. A normal failure can discard this stage.
    if [ -f "$TX" ] && [ "$(cat "$TX")" = "${W##*/}" ]; then rm -f "$TX"; fi
    rm -rf "$W"
  fi
  if [ "$SUCCESS" = 1 ]; then
    rm -f "$BASE/setup-error"
  else
    printf '%s\n' "$REASON" > "$BASE/setup-error"
  fi
  rm -f "$RUN/owner" "$RUN/owner.tmp" "$RUN/pid" "$RUN/state" "$RUN/state.tmp" "$RUN/stop"
  rmdir "$RUN" || true
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
write_run_identity
say(){ printf 'INSTALLING %s\n' "$1" > "$RUN/state.tmp"; mv "$RUN/state.tmp" "$RUN/state"; }
check_stop(){ [ ! -e "$RUN/stop" ] || die "Installation cancelled"; }
say CHECK
rm -f "$BASE/setup-error"
# Accept a single unambiguous IPv4 default via a physical LAN/Wi-Fi device.
network_path() {
  ROUTES=$(ip -4 route show default) || return 1
  printf '%s\n' "$ROUTES" | awk '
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
if ip link show novatvtest >/dev/null 2>&1; then die "Existing VPN interface"; fi
for route in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32 162.159.198.1/32; do
  R=$(ip -4 route show exact "$route") || die "Route inspection failed"
  [ -z "$R" ] || die "Existing VPN route"
done
if awk 'FNR>1 && ($2 ~ /:071B$/ || $2 ~ /:4968$/) && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then die "Local VPN proxy port occupied"; fi
# Sizes derived from the exact checksum-verified release archives at build time.
# Reserve 32 MiB for the filesystem plus a 4 MiB setup/metadata margin.
case "$ARCH" in
  arm64) set -- @SPACE_ARM64@;;
  armv7) set -- @SPACE_ARMV7@;;
  *) die "Unsupported CPU: $(uname -m)";;
esac
[ "$#" = 6 ] || die "Missing installation size table"
for n in "$@"; do case "$n" in ''|*[!0-9]*) die "Invalid installation size table";; esac; done
HELPER_K=$1; XZIP_K=$2; X_K=$3; AZIP_K=$4; A_K=$5; H_K=$6
RESERVE=36864
require_space(){
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) die "Cannot determine free space";; esac
  [ "$FREE" -ge "$1" ] || die "Free space: $((FREE/1024)) MiB; need $((($1+1023)/1024)) MiB ($2)"
}
P1=$((HELPER_K+XZIP_K+X_K))
P2=$((HELPER_K+X_K+AZIP_K+A_K))
P3=$((HELPER_K+X_K+A_K+H_K))
PEAK=$P1; [ "$P2" -le "$PEAK" ] || PEAK=$P2; [ "$P3" -le "$PEAK" ] || PEAK=$P3
SRC=""
for d in /media/developer/apps/usr/palm/applications/com.novatunnel.tv/backend /media/cryptofs/apps/usr/palm/applications/com.novatunnel.tv/backend; do
  if [ -f "$d/controller.sh" ] && [ -f "$d/$HELPER" ] && [ -f "$d/seed.json" ]; then SRC="$d"; break; fi
done
[ -n "$SRC" ] || die "Bundled components not found"
resume_commit(){
  [ -f "$W/manifest" ] && [ ! -L "$W/manifest" ] || die "Missing setup checksum manifest"
  [ "$(wc -l < "$W/manifest")" = 7 ] || die "Invalid setup checksum manifest"
  for f in $FILES; do
    HASH=$(awk -v f="$f" '$2==f&&NF==2{n++;v=$1}END{if(n==1)print v}' "$W/manifest")
    printf '%s\n' "$HASH" | grep -Eq '^[0-9a-f]{64}$' || die "Invalid setup checksum manifest"
    case "$f" in controller.sh) [ "$HASH" = '@CONTROLLER_SHA@' ] || die "Install package has changed; original version required";; catalog-tool) [ "$HASH" = "$HELPER_SHA" ] || die "Install package changed";; seed.json) [ "$HASH" = '@SEED_SHA@' ] || die "Install package changed";; esac
    if [ -f "$BASE/$f" ] && [ ! -L "$BASE/$f" ] && [ ! -e "$W/$f" ]; then P="$BASE/$f"
    elif [ -f "$W/$f" ] && [ ! -L "$W/$f" ] && [ ! -e "$BASE/$f" ] && [ ! -L "$BASE/$f" ]; then P="$W/$f"
    else die "Conflicting or missing setup component: $f"; fi
    printf '%s  %s\n' "$HASH" "$P" | sha256sum -c - >/dev/null || die "Setup checksum mismatch: $f"
  done
  COMMITTING=1
  for f in xray aether hev catalog-tool aether-masque.toml seed.json controller.sh; do
    check_stop
    if [ -f "$W/$f" ]; then mv "$W/$f" "$BASE/$f" || die "Component installation failed"; fi
  done
  [ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.34' ] || die "Controller version mismatch"
  printf '%s\n' OFF > "$BASE/last-state"
  sync
  SUCCESS=1
}
if [ -f "$TX" ]; then
  read -r STAGE EXTRA < "$TX" || die "Invalid setup transaction"
  [ -z "$EXTRA" ] && printf '%s\n' "$STAGE" | grep -Eq '^\.setup\.[A-Za-z0-9]{6}$' || die "Invalid setup transaction"
  W="$BASE/$STAGE"
  [ -d "$W" ] && [ ! -L "$W" ] && [ "$(stat -c '%u:%a' "$W")" = 0:700 ] || die "Unsafe setup staging directory"
  say FINISH
  if [ -f "$W/manifest" ]; then resume_commit; exit 0; fi
  for f in $FILES; do [ ! -e "$BASE/$f" ] && [ ! -L "$BASE/$f" ] || die "Partial setup missing checksum manifest"; done
  rm -rf "$W"; rm -f "$TX"; W=""
fi
require_space "$((PEAK+RESERVE))" setup
W=$(mktemp -d "$BASE/.setup.XXXXXX")
OWN_STAGE=1
printf '%s\n' "${W##*/}" > "$W/transaction"
mv "$W/transaction" "$TX"
sync
for f in controller.sh catalog-tool; do
  name="$f"; [ "$f" != catalog-tool ] || name="$HELPER"
  cp "$SRC/$name" "$W/$f" || die "Cannot copy bundled components"; chmod 700 "$W/$f"; done
(cd "$W" && printf '%s  controller.sh\n%s  catalog-tool\n' '@CONTROLLER_SHA@' "$HELPER_SHA" | sha256sum -c - >/dev/null) || die "Bundled checksum mismatch"
cp "$SRC/seed.json" "$W/seed.json" || die "Bundled seed missing"
(cd "$W" && printf '%s  seed.json\n' '@SEED_SHA@' | sha256sum -c - >/dev/null) || die "Bundled seed checksum mismatch"
sh -n "$W/controller.sh" || die "Controller syntax failed"
fetch(){
  check_stop
  curl -4fsSL --proto '=https' --proto-redir '=https' --max-time 180 --max-filesize "$(($4*1024))" "$1" -o "$W/$2" || die "Download failed: $2"
  printf '%s  %s\n' "$3" "$W/$2" | sha256sum -c - >/dev/null || die "Checksum mismatch: $2"
}
say XRAY
require_space "$((XZIP_K+X_K+RESERVE))" Xray
if [ "$ARCH" = armv7 ]; then
fetch 'https://github.com/XTLS/Xray-core/releases/download/v26.12.22/Xray-linux-arm32-v7a.zip' xray.zip e3cc6a228c80c19083cb5a4499d84c060bfa27f8273af22ef88a74ca0aa3cfe6 "$XZIP_K"
else
fetch 'https://github.com/XTLS/Xray-core/releases/download/v26.12.22/Xray-linux-arm64-v8a.zip' xray.zip 8285bb6947cd549abdee391ec022860bdf1230a410b4fc57bd2ecbedbe9c4bd6 "$XZIP_K"
fi
unzip -o "$W/xray.zip" xray -d "$W" >/dev/null || die "Xray extraction failed"
rm -f "$W/xray.zip"
require_space "$((AZIP_K+A_K+RESERVE))" Aether
say AETHER
if [ "$ARCH" = armv7 ]; then
fetch 'https://github.com/patterniha/Aether/releases/download/v2.5.4/aether-linux-armv7-musl.tar.gz' aether.tar.gz 696222e87da45cbfaf77049e2320f7a03a1ef0b50dd9ed5d4ef8c019ee526474 "$AZIP_K"
else
fetch 'https://github.com/patterniha/Aether/releases/download/v2.5.4/aether-linux-aarch64-musl.tar.gz' aether.tar.gz be6e8499dcf649f53120cb979efcdcb4712e859d17b037809e89b8c7d3e0215e "$AZIP_K"
fi
tar -xzf "$W/aether.tar.gz" -C "$W" aether || die "Aether extraction failed"
rm -f "$W/aether.tar.gz"
require_space "$((H_K+RESERVE))" Hev
say HEV
if [ "$ARCH" = armv7 ]; then
fetch 'https://github.com/heiher/hev-socks5-tunnel/releases/download/2.21.0/hev-socks5-tunnel-linux-arm32' hev 0eef9931bc319dc91e68ce31e30f3be465805a40f1b324ac1deabc22e021f618 "$H_K"
else
fetch 'https://github.com/heiher/hev-socks5-tunnel/releases/download/2.21.0/hev-socks5-tunnel-linux-arm64' hev 06d08f6f9f14a7531b929a80db46e7157c7fbf71ea633bee7c6e2592b0af69ca "$H_K"
fi
chmod 700 "$W/xray" "$W/aether" "$W/hev"
"$W/xray" version >/dev/null 2>&1 || die "Xray incompatible"
"$W/aether" --version >/dev/null 2>&1 || die "Aether incompatible"
# Exercise catalog helper before publishing files, with no external input.
printf '[]\n' > "$W/empty.json"
"$W/catalog-tool" list "$W/empty.json" >/dev/null || die "Catalog helper incompatible"
"$W/catalog-tool" list "$W/seed.json" >/dev/null || die "Bundled seed invalid"
check_stop
require_space "$RESERVE" WARP
say WARP
cd "$W"
OK=0
# Registration has no TUN and does not change system routes.
for GATEWAY in 162.159.198.2 162.159.198.1; do
  for PORT in 500 443 1701; do
    check_stop
    [ "$(network_path)" = "$NET" ] || die "Network changed during installation; retry"
    "$W/aether" --masque --peer "$GATEWAY:$PORT" --tls-verify --bind 127.0.0.1:1819 --masque-config "$W/aether-masque.toml" >"$W/registration.log" 2>&1 &
    A=$!
    N=0
    while [ "$N" -lt 4 ]; do
      check_stop
      kill -0 "$A" 2>/dev/null || break
      if curl -q -4fsS --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 5 https://www.cloudflare.com/cdn-cgi/trace | grep -q '^warp=on$'; then OK=1; break; fi
      N=$((N+1)); [ "$N" -ge 4 ] || sleep 3
    done
    kill "$A" 2>/dev/null || true; wait "$A" 2>/dev/null || true; A=""
    [ "$OK" = 0 ] || break
  done
  [ "$OK" = 0 ] || break
done
[ "$OK" = 1 ] && [ -s "$W/aether-masque.toml" ] || die "WARP registration could not be verified on available gateways"
chmod 600 "$W/aether-masque.toml"
check_stop
require_space 32768 finish
say FINISH
for f in $FILES; do [ ! -e "$BASE/$f" ] && [ ! -L "$BASE/$f" ] || die "Installation changed concurrently"; done
# Commit only after the checksum journal is durable. Interrupted moves are resumed.
(cd "$W" && sha256sum $FILES > manifest.tmp && mv manifest.tmp manifest) || die "Cannot write setup checksum manifest"
sync
resume_commit
