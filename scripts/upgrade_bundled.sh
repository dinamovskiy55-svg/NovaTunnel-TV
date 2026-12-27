#!/bin/sh
# This fixed command is embedded in the installed app at build time.
# Public alpha: checksum-pinned Xray, Aether and HEV; no network download, system partition writes, or key changes.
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
W=""; B=""; CHANGED=0; SUCCESS=0; UPDATE_FILES=""
cleanup(){
  trap - EXIT INT TERM HUP
  if [ "$CHANGED" = 1 ] && [ "$SUCCESS" = 0 ]; then
    FAILED=0
    for f in $UPDATE_FILES; do
      if [ "$f" = seed.json ] && [ ! -f "$B/$f" ]; then
        rm -f "$BASE/$f" || FAILED=1
      elif [ "$B/$f" -ef "$BASE/$f" ]; then
        : # This file was not replaced yet.
      else
        rm -f "$W/$f" && ln "$B/$f" "$W/$f" && mv -f "$W/$f" "$BASE/$f" || FAILED=1
      fi
    done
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
# Verify the package even if the corresponding installed file is unchanged.
# Only stage changed binaries. Backup hard links stay on the same filesystem;
# all replacements use rename, never overwrite a shared inode in place.
component(){
  case "$1" in
    controller.sh) NAME=controller.sh; SUM='@CONTROLLER_SHA@';;
    catalog-tool) NAME="$HELPER"; SUM="$HELPER_SHA";;
    xray) NAME="$XRAY"; SUM="$XRAY_SHA";;
    aether) NAME="aether-$ARCH"; SUM="$AETHER_SHA";;
    hev) NAME="hev-$ARCH"; SUM="$HEV_SHA";;
    seed.json) NAME=seed.json; SUM='@SEED_SHA@';;
  esac
}
matches(){ [ -f "$1" ] && [ ! -L "$1" ] && printf '%s  %s\n' "$2" "$1" | sha256sum -c - >/dev/null 2>&1; }
NEED=40960
for f in xray aether hev catalog-tool controller.sh seed.json; do
  component "$f"
  matches "$SRC/$NAME" "$SUM" || die "Bundled checksum mismatch: $f"
  if ! matches "$BASE/$f" "$SUM"; then
    UPDATE_FILES="$UPDATE_FILES $f"
    K=$(file_kib "$SRC/$NAME") || die "Cannot size upgrade component"
    NEED=$((NEED+K))
  fi
done
# No catalog or identity is modified; keep independent catalog snapshots.
for f in countries.json personal.json seed.json; do
  if [ -f "$BASE/$f" ]; then
    [ ! -L "$BASE/$f" ] || die "Unsafe catalog file"
    if [ "$f" != seed.json ]; then
      K=$(file_kib "$BASE/$f") || die "Cannot size catalog"
      NEED=$((NEED+K))
    fi
  fi
done
[ "$FREE" -ge "$NEED" ] || die "Not enough space: available $((FREE/1024)) MiB, need $(((NEED+1023)/1024)) MiB (includes 40 MiB reserve)"
W=$(mktemp -d "$BASE/.upgrade.XXXXXX") || die "Cannot create staging directory"
for f in $UPDATE_FILES; do
  component "$f"
  cp "$SRC/$NAME" "$W/$f" || die "Copy failed: $f"
  chmod 700 "$W/$f" || die "Permission change failed: $f"
  matches "$W/$f" "$SUM" || die "Staged checksum mismatch: $f"
done
chosen(){ if [ -f "$W/$1" ]; then printf '%s\n' "$W/$1"; else printf '%s\n' "$BASE/$1"; fi; }
CHECK_AETHER=$(chosen aether); CHECK_XRAY=$(chosen xray); CHECK_HELPER=$(chosen catalog-tool)
"$CHECK_AETHER" --version >/dev/null 2>&1 || die "Aether incompatible"
"$CHECK_XRAY" version | grep -q 'Xray 26\.12\.22' || die "Xray incompatible"
"$CHECK_HELPER" list "$(chosen seed.json)" >/dev/null || die "Bundled seed invalid"
sh -n "$(chosen controller.sh)" || die "Controller syntax failed"
if [ -s "$BASE/countries.json" ]; then "$CHECK_HELPER" list "$BASE/countries.json" >/dev/null || die "Catalog compatibility failed"; fi
if [ -s "$BASE/personal.json" ]; then "$CHECK_HELPER" personal-count "$BASE/personal.json" >/dev/null || die "Personal catalog compatibility failed"; fi
if [ -z "$UPDATE_FILES" ]; then
  [ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.25' ] || die "Version check failed"
  SUCCESS=1; printf '%s\n' UPGRADE_OK; exit 0
fi
B=$(mktemp -d "$BASE/backup.XXXXXX") || die "Cannot create backup directory"
for f in xray aether hev catalog-tool controller.sh seed.json; do
  if [ -f "$BASE/$f" ]; then ln "$BASE/$f" "$B/$f" || die "Cannot preserve backup: $f"; fi
done
for f in countries.json personal.json; do
  if [ -f "$BASE/$f" ]; then cp -p "$BASE/$f" "$B/$f" || die "Cannot preserve catalog backup: $f"; fi
done
printf '%s\n' "$B" > "$W/backup-path" || die "Cannot save backup pointer"
[ ! -e "$RUN/stop" ] || die "Update cancelled"
CHANGED=1
for f in $UPDATE_FILES; do
  mv "$W/$f" "$BASE/$f" || die "Cannot install component: $f"
done
[ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.25' ] || die "Version check failed"
mv "$W/backup-path" "$BASE/private-alpha-backup"
SUCCESS=1
printf '%s\n' 'UPGRADE_OK'
