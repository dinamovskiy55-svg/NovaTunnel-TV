#!/bin/sh
# This fixed command is embedded in the installed app at build time.
# No user input, network download, system partition writes, or key changes.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
die(){ printf 'ERROR: %s\n' "$*"; exit 1; }
[ "$(id -u)" = 0 ] || die "Homebrew root service required"
case "$(uname -m)" in
  aarch64) ARCH=arm64; HELPER=catalog-tool; HELPER_SHA='@CATALOG_SHA@';;
  armv7l|armv7) ARCH=armv7; HELPER=catalog-tool-armv7; HELPER_SHA='@CATALOG_ARM_SHA@';;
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
  if [ -f "$d/controller.sh" ] && [ -f "$d/$HELPER" ]; then SRC="$d"; break; fi
done
[ -n "$SRC" ] || die "Bundled modules not found"
mkdir "$RUN" 2>/dev/null || die "Stop VPN and server scan first"
W=""; B=""; CHANGED=0; SUCCESS=0
cleanup(){
  trap - EXIT INT TERM HUP
  if [ "$CHANGED" = 1 ] && [ "$SUCCESS" = 0 ]; then
    mv -f "$B/controller.sh" "$BASE/controller.sh" && mv -f "$B/catalog-tool" "$BASE/catalog-tool" || printf 'ERROR: rollback incomplete; inspect backup %s\n' "$B"
  fi
  if [ -n "$W" ]; then rm -f "$W/controller.sh" "$W/catalog-tool"; rmdir "$W" || true; fi
  rm -f "$RUN/pid" "$RUN/state" "$RUN/stop"
  rmdir "$RUN" || true
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
printf '%s\n' "$$" > "$RUN/pid"
printf '%s\n' UPGRADING > "$RUN/state"
if ip link show novatvtest >/dev/null 2>&1; then die "Existing VPN interface"; fi
for route in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32; do
  routes=$(ip -4 route show exact "$route") || die "Route inspection failed"
  [ -z "$routes" ] || die "Existing VPN route: $route"
done
W=$(mktemp -d "$BASE/.upgrade.XXXXXX")
for f in controller.sh catalog-tool; do
  name="$f"; [ "$f" != catalog-tool ] || name="$HELPER"
  cp "$SRC/$name" "$W/$f" || die "Copy failed"; chmod 700 "$W/$f"; done
(cd "$W" && printf '%s  controller.sh\n%s  catalog-tool\n' '@CONTROLLER_SHA@' "$HELPER_SHA" | sha256sum -c - >/dev/null) || die "Bundled checksum mismatch"
sh -n "$W/controller.sh" || die "Controller syntax failed"
if [ -s "$BASE/countries.json" ]; then "$W/catalog-tool" list "$BASE/countries.json" >/dev/null || die "Catalog compatibility failed"; fi
B=$(mktemp -d "$BASE/backup.XXXXXX")
cp -p "$BASE/controller.sh" "$B/controller.sh"
cp -p "$BASE/catalog-tool" "$B/catalog-tool"
[ ! -e "$RUN/stop" ] || die "Update cancelled"
CHANGED=1
mv "$W/catalog-tool" "$BASE/catalog-tool"
mv "$W/controller.sh" "$BASE/controller.sh"
[ "$(/bin/sh "$BASE/controller.sh" version)" = '0.7.2' ] || die "Version check failed"
SUCCESS=1
printf '%s\n' 'UPGRADE_OK'
