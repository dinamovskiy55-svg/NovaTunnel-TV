#!/bin/sh
# This fixed command is embedded in the installed app at build time.
# Private alpha includes checksum-pinned Xray, Aether and HEV. No network download, system partition writes, or key changes.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
die(){ printf 'ERROR: %s\n' "$*"; exit 1; }
[ "$(id -u)" = 0 ] || die "Homebrew root service required"
case "$(uname -m)" in
  aarch64) ARCH=arm64; HELPER=catalog-tool; HELPER_SHA='@CATALOG_SHA@'; XRAY=xray-arm64; XRAY_SHA='@XRAY_ARM64_SHA@'; AETHER_SHA='@AETHER_ARM64_SHA@'; HEV_SHA='@HEV_ARM64_SHA@';;
  armv7l|armv7) ARCH=armv7; HELPER=catalog-tool-armv7; HELPER_SHA='@CATALOG_ARM_SHA@'; XRAY=xray-armv7; XRAY_SHA='@XRAY_ARMV7_SHA@'; AETHER_SHA='@AETHER_ARMV7_SHA@'; HEV_SHA='@HEV_ARMV7_SHA@';;
  *) ARCH=unsupported;;
esac
[ "$ARCH" != unsupported ] || die "Unsupported CPU: $(uname -m)"
[ -d "$BASE" ] && [ ! -L "$BASE" ] || die "Existing NovaTunnel installation required"
[ "$(stat -c '%u:%a' "$BASE")" = 0:700 ] || die "Unsafe controller directory"
for f in xray aether hev controller.sh catalog-tool; do
  [ -f "$BASE/$f" ] && [ ! -L "$BASE/$f" ] && [ -x "$BASE/$f" ] || die "Existing component missing: $f"
done
[ -s "$BASE/aether-masque.toml" ] && [ ! -L "$BASE/aether-masque.toml" ] || die "Existing WARP identity required"
SRC=""
for d in /media/developer/apps/usr/palm/applications/com.novatunnel.tv/backend /media/cryptofs/apps/usr/palm/applications/com.novatunnel.tv/backend; do
  if [ -f "$d/controller.sh" ] && [ -f "$d/$HELPER" ] && [ -f "$d/$XRAY" ] && [ -f "$d/aether-$ARCH" ] && [ -f "$d/hev-$ARCH" ] && [ -f "$d/seed.json" ]; then SRC="$d"; break; fi
done
[ -n "$SRC" ] || die "Bundled modules not found"
mkdir "$RUN" 2>/dev/null || die "Stop VPN and server scan first"
W=""; B=""; CHANGED=0; SUCCESS=0
cleanup(){
  trap - EXIT INT TERM HUP
  if [ "$CHANGED" = 1 ] && [ "$SUCCESS" = 0 ]; then
    FAILED=0
    for f in xray aether hev catalog-tool controller.sh; do
      cp -p "$B/$f" "$W/$f" && mv -f "$W/$f" "$BASE/$f" || FAILED=1
    done
    if [ -f "$B/seed.json" ]; then
      cp -p "$B/seed.json" "$W/seed.json" && mv -f "$W/seed.json" "$BASE/seed.json" || FAILED=1
    else
      rm -f "$BASE/seed.json" || FAILED=1
    fi
    [ "$FAILED" = 0 ] || printf 'ERROR: rollback incomplete; inspect backup %s\n' "$B"
  fi
  if [ -n "$W" ]; then rm -f "$W/controller.sh" "$W/catalog-tool" "$W/xray" "$W/aether" "$W/hev" "$W/seed.json" "$W/backup-path"; rmdir "$W" || true; fi
  rm -f "$RUN/pid" "$RUN/state" "$RUN/stop"
  rmdir "$RUN" || true
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
printf '%s\n' "$$" > "$RUN/pid"
printf '%s\n' UPGRADING > "$RUN/state"
if ip link show novatvtest >/dev/null 2>&1; then die "Existing VPN interface"; fi
for route in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32 162.159.198.1/32; do
  routes=$(ip -4 route show exact "$route") || die "Route inspection failed"
  [ -z "$routes" ] || die "Existing VPN route: $route"
done
FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
case "$FREE" in ''|*[!0-9]*) die "Cannot determine free space";; esac
# Account for all staged and backed-up files, rounded to allocation units.
file_kib(){ BYTES=$(wc -c < "$1") || return 1; printf '%s\n' "$((((BYTES+4095)/4096)*4))"; }
NEED=40960
for f in "$SRC/$XRAY" "$SRC/$HELPER" "$SRC/controller.sh" "$BASE/xray" "$BASE/catalog-tool" "$BASE/controller.sh" "$SRC/aether-$ARCH" "$SRC/hev-$ARCH" "$BASE/aether" "$BASE/hev" "$SRC/seed.json"; do
  K=$(file_kib "$f") || die "Cannot size upgrade component"
  NEED=$((NEED+K))
done
for f in countries.json personal.json seed.json; do
  if [ -f "$BASE/$f" ]; then
    [ ! -L "$BASE/$f" ] || die "Unsafe catalog file"
    K=$(file_kib "$BASE/$f") || die "Cannot size catalog"
    NEED=$((NEED+K))
  fi
done
[ "$FREE" -ge "$NEED" ] || die "Not enough space for upgrade and rollback"
W=$(mktemp -d "$BASE/.upgrade.XXXXXX")
for f in controller.sh catalog-tool; do
  name="$f"; [ "$f" != catalog-tool ] || name="$HELPER"
  cp "$SRC/$name" "$W/$f" || die "Copy failed"; chmod 700 "$W/$f"; done
(cd "$W" && printf '%s  controller.sh\n%s  catalog-tool\n' '@CONTROLLER_SHA@' "$HELPER_SHA" | sha256sum -c - >/dev/null) || die "Bundled checksum mismatch"
cp "$SRC/$XRAY" "$W/xray" || die "Xray copy failed"; chmod 700 "$W/xray"
(cd "$W" && printf '%s  xray\n' "$XRAY_SHA" | sha256sum -c - >/dev/null) || die "Xray checksum mismatch"
for f in aether hev; do
  cp "$SRC/$f-$ARCH" "$W/$f" || die "Core copy failed"
  chmod 700 "$W/$f"
done
(cd "$W" && printf '%s  aether\n%s  hev\n' "$AETHER_SHA" "$HEV_SHA" | sha256sum -c - >/dev/null) || die "Aether/HEV checksum mismatch"
"$W/aether" --version >/dev/null 2>&1 || die "Aether incompatible"
"$W/xray" version | grep -q 'Xray 26\.12\.22' || die "Xray incompatible"
cp "$SRC/seed.json" "$W/seed.json" || die "Bundled seed copy failed"
(cd "$W" && printf '%s  seed.json\n' '@SEED_SHA@' | sha256sum -c - >/dev/null) || die "Bundled seed checksum mismatch"
"$W/catalog-tool" list "$W/seed.json" >/dev/null || die "Bundled seed invalid"
sh -n "$W/controller.sh" || die "Controller syntax failed"
if [ -s "$BASE/countries.json" ]; then "$W/catalog-tool" list "$BASE/countries.json" >/dev/null || die "Catalog compatibility failed"; fi
if [ -s "$BASE/personal.json" ]; then "$W/catalog-tool" personal-count "$BASE/personal.json" >/dev/null || die "Personal catalog compatibility failed"; fi
B=$(mktemp -d "$BASE/backup.XXXXXX")
cp -p "$BASE/controller.sh" "$B/controller.sh"
cp -p "$BASE/catalog-tool" "$B/catalog-tool"
cp -p "$BASE/xray" "$B/xray"
cp -p "$BASE/aether" "$B/aether"
cp -p "$BASE/hev" "$B/hev"
for f in countries.json personal.json seed.json; do if [ -f "$BASE/$f" ]; then cp -p "$BASE/$f" "$B/$f"; fi; done
printf '%s\n' "$B" > "$W/backup-path"
[ ! -e "$RUN/stop" ] || die "Update cancelled"
CHANGED=1
mv "$W/xray" "$BASE/xray"
mv "$W/aether" "$BASE/aether"
mv "$W/hev" "$BASE/hev"
mv "$W/catalog-tool" "$BASE/catalog-tool"
mv "$W/seed.json" "$BASE/seed.json"
mv "$W/controller.sh" "$BASE/controller.sh"
[ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.4' ] || die "Version check failed"
mv "$W/backup-path" "$BASE/private-alpha-backup"
SUCCESS=1
printf '%s\n' 'UPGRADE_OK'
