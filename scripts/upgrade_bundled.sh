#!/bin/sh
# This fixed command is embedded in the installed app at build time.
# Public alpha: checksum-pinned Xray, Aether and HEV; no network download, system partition writes, or key changes.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"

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
[ -s "$BASE/aether-masque.toml" ] && [ ! -L "$BASE/aether-masque.toml" ] || die "Existing WARP identity required"
SRC=""
for d in /media/developer/apps/usr/palm/applications/com.novatunnel.tv/backend /media/cryptofs/apps/usr/palm/applications/com.novatunnel.tv/backend; do
  if [ -f "$d/controller.sh" ] && [ -f "$d/$HELPER" ] && [ -f "$d/$XRAY" ] && [ -f "$d/aether-$ARCH" ] && [ -f "$d/hev-$ARCH" ] && [ -f "$d/seed.json" ]; then SRC="$d"; break; fi
done
[ -n "$SRC" ] || die "Bundled modules not found"
TXN="$BASE/.upgrade-transaction"
managed_upgrade_lock() { [ -f "$RUN/upgrade-managed" ] && [ ! -L "$RUN/upgrade-managed" ] && [ "$(cat "$RUN/upgrade-managed" 2>/dev/null)" = NOVA_JOURNAL_V1 ]; }
FILES="xray aether hev catalog-tool controller.sh seed.json"
W=""; B=""; CHANGED=0; SUCCESS=0; UPDATE_FILES=""
backup_layout() (
  D="$1"
  case "$D" in "$BASE"/backup.??????) ;; *) exit 1;; esac
  printf '%s\n' "${D##*/}" | grep -Eq '^backup\.[A-Za-z0-9]{6}$' || exit 1
  [ -d "$D" ] && [ ! -L "$D" ] && [ "$(stat -c '%u:%a' "$D")" = 0:700 ] || exit 1
  for f in xray aether hev catalog-tool controller.sh; do
    [ -f "$D/$f" ] && [ ! -L "$D/$f" ] && [ -x "$D/$f" ] || exit 1
  done
  # The legacy format is recognizable by its exact fixed file set.
  # Never prune a manually extended directory or a symlink.
  for P in "$D"/* "$D"/.[!.]* "$D"/..?*; do
    [ -e "$P" ] || [ -L "$P" ] || continue
    case "${P##*/}" in xray|aether|hev|catalog-tool|controller.sh|seed.json|countries.json|personal.json|backup.sha256) ;;
      *) exit 1;; esac
    [ -f "$P" ] && [ ! -L "$P" ] || exit 1
  done
)
backup_verified() (
  D="$1"; backup_layout "$D" || exit 1
  [ -f "$D/backup.sha256" ] && [ ! -L "$D/backup.sha256" ] || exit 1
  # Never let a checksum manifest reference any path outside this directory.
  awk 'NF!=2 || length($1)!=64 || $1~/[^0-9a-f]/ || $2!~/^(xray|aether|hev|catalog-tool|controller.sh|seed.json)$/ || seen[$2]++ {bad=1} END{exit bad||!seen["xray"]||!seen["aether"]||!seen["hev"]||!seen["catalog-tool"]||!seen["controller.sh"]}' "$D/backup.sha256" || exit 1
  if [ -f "$D/seed.json" ]; then grep -Eq '  seed\.json$' "$D/backup.sha256" || exit 1; fi
  (cd "$D" && sha256sum -c backup.sha256 >/dev/null 2>&1)
)
prune_backups() (
  # Only recognizable app-created backup directories, only while disconnected
  # and holding the upgrade lock. Preserve the active rollback pointer and one
  # additional recent backup. Unknown files/paths and journaled updates remain untouched.
  [ ! -e "$TXN" ] && [ ! -L "$TXN" ] || exit 0
  KEEP_POINTER=""
  if [ -f "$BASE/private-alpha-backup" ] && [ ! -L "$BASE/private-alpha-backup" ]; then
    read -r KEEP_POINTER < "$BASE/private-alpha-backup" || KEEP_POINTER=""
    backup_layout "$KEEP_POINTER" || KEEP_POINTER=""
  fi
  EXTRA=0; LIMIT=2; [ -z "$KEEP_POINTER" ] || LIMIT=1
  # BASE is a fixed root-owned path without whitespace; every member is validated.
  for D in $(ls -dt "$BASE"/backup.?????? 2>/dev/null || true); do
    backup_layout "$D" || continue
    [ "$D" != "$KEEP_POINTER" ] || continue
    if [ "$EXTRA" -lt "$LIMIT" ]; then EXTRA=$((EXTRA+1)); continue; fi
    # Delete only the fixed backup copies, never the originals or current identity.
    for f in xray aether hev catalog-tool controller.sh seed.json countries.json personal.json backup.sha256; do
      rm -f "$D/$f" || exit 1
    done
    rmdir "$D" || exit 1
  done
)
offline_routes() {
  if ip link show novatvtest >/dev/null 2>&1; then die "Existing VPN interface"; fi
  for route in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32 162.159.198.1/32; do
    routes=$(ip -4 route show exact "$route") || die "Route inspection failed"
    [ -z "$routes" ] || die "Existing VPN route: $route"
  done
}
recovery_quiet() (
  # Never repair while an actual VPN process or route still exists.
  LINKS=$(ip link show 2>/dev/null) || exit 1
  if printf '%s\n' "$LINKS" | grep -Eq '^[0-9]+: novatvtest(:|@)'; then exit 1; fi
  for ROUTE in ::/1 8000::/1; do
    REMAIN=$(ip -6 route show exact "$ROUTE" 2>/dev/null) || exit 1
    [ -z "$REMAIN" ] || exit 1
  done
  [ -r /proc/1/stat ] || exit 1
  for PROC in /proc/[0-9]*; do
    EXE=$(readlink "$PROC/exe" 2>/dev/null) || EXE=""
    case "$EXE" in "$BASE/xray"|"$BASE/aether"|"$BASE/hev"|"$BASE/catalog-tool"|"$BASE/xray (deleted)"|"$BASE/aether (deleted)"|"$BASE/hev (deleted)"|"$BASE/catalog-tool (deleted)") exit 1;; esac
    if [ -r "$PROC/cmdline" ] && tr '\000' '\n' < "$PROC/cmdline" 2>/dev/null | grep -Fxq "$BASE/controller.sh"; then exit 1; fi
  done
)
stale_upgrade_lock() (
  [ -d "$RUN" ] && [ ! -L "$RUN" ] && [ -f "$RUN/state" ] && [ ! -L "$RUN/state" ] || exit 1
  [ "$(cat "$RUN/state" 2>/dev/null)" = UPGRADING ] || exit 1
  [ -f "$RUN/pid" ] && [ ! -L "$RUN/pid" ] || exit 1
  read -r P < "$RUN/pid" || exit 1
  case "$P" in ''|*[!0-9]*) exit 1;; esac
  [ "$P" -gt 1 ] || exit 1
  if kill -0 "$P" 2>/dev/null && ! owner_changed "$P"; then
    MT=$(stat -c %Y "$RUN/pid" 2>/dev/null) || exit 1
    BT=$(awk '$1=="btime"{print $2}' /proc/stat) || exit 1
    case "$MT:$BT" in *[!0-9:]*|:*|*:) exit 1;; esac
    [ "$MT" -gt 0 ] && [ "$BT" -gt 0 ] && [ "$MT" -lt "$BT" ] || exit 1
  fi
  # Only the obsolete update lock files may be removed.
  for F in "$RUN"/* "$RUN"/.[!.]* "$RUN"/..?*; do
    [ -e "$F" ] || [ -L "$F" ] || continue
    case "${F##*/}" in pid|owner|owner.tmp|state|state.tmp|stop|txn.tmp|backup-pointer.tmp|upgrade-managed|stage) ;;
      *) exit 1;; esac
    [ -f "$F" ] && [ ! -L "$F" ] || exit 1
  done
)
clear_stale_repair() (
  RLOCK="$RUN/.repair"
  [ -d "$RLOCK" ] && [ ! -L "$RLOCK" ] || exit 1
  if [ -f "$RLOCK/pid" ] && [ ! -L "$RLOCK/pid" ] && read -r RP < "$RLOCK/pid"; then
    case "$RP" in ''|*[!0-9]*) exit 1;; esac
    [ "$RP" -gt 1 ] || exit 1
    if kill -0 "$RP" 2>/dev/null && ! (RUN="$RLOCK"; owner_changed "$RP"); then
      MT=$(stat -c %Y "$RLOCK/pid" 2>/dev/null) || exit 1
      BT=$(awk '$1=="btime"{print $2}' /proc/stat) || exit 1
      case "$MT:$BT" in *[!0-9:]*|:*|*:) exit 1;; esac
      [ "$MT" -gt 0 ] && [ "$MT" -lt "$BT" ] || exit 1
    fi
  else
    MT=$(stat -c %Y "$RLOCK" 2>/dev/null) || exit 1
    BT=$(awk '$1=="btime"{print $2}' /proc/stat) || exit 1
    case "$MT:$BT" in *[!0-9:]*|:*|*:) exit 1;; esac
    [ "$MT" -gt 0 ] && [ "$MT" -lt "$BT" ] || exit 1
  fi
  for f in "$RLOCK"/* "$RLOCK"/.[!.]* "$RLOCK"/..?*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    case "${f##*/}" in pid|owner|owner.tmp) ;; *) exit 1;; esac
    [ -f "$f" ] && [ ! -L "$f" ] || exit 1
  done
  rm -f "$RLOCK/pid" "$RLOCK/owner" "$RLOCK/owner.tmp" && rmdir "$RLOCK"
)
restore_transaction() (
  [ -f "$TXN" ] && [ ! -L "$TXN" ] || exit 1
  read -r BN WN EXTRA < "$TXN" || exit 1
  [ -z "$EXTRA" ] || exit 1
  printf '%s\n' "$BN" | grep -Eq '^backup\.[A-Za-z0-9]{6}$' || exit 1
  printf '%s\n' "$WN" | grep -Eq '^\.upgrade\.[A-Za-z0-9]{6}$' || exit 1
  OLD="$BASE/$BN"; STAGE="$BASE/$WN"
  backup_verified "$OLD" || exit 1
  R=$(mktemp -d "$BASE/.restore.XXXXXX") || exit 1
  trap 'for f in xray aether hev catalog-tool controller.sh seed.json; do rm -f "$R/$f"; done; rmdir "$R" 2>/dev/null || true' EXIT
  for f in $FILES; do
    [ ! -L "$BASE/$f" ] || exit 1
    if [ -f "$OLD/$f" ]; then
      if [ "$OLD/$f" -ef "$BASE/$f" ]; then continue; fi
      ln "$OLD/$f" "$R/$f" && mv -f "$R/$f" "$BASE/$f" || exit 1
      [ "$OLD/$f" -ef "$BASE/$f" ] || exit 1
    elif [ "$f" = seed.json ]; then
      rm -f "$BASE/$f" || exit 1
    else exit 1; fi
  done
  sync || exit 1
  printf '%s\n' "$OLD" > "$RUN/backup-pointer.tmp" && mv "$RUN/backup-pointer.tmp" "$BASE/private-alpha-backup" || exit 1
  sync || exit 1
  rm -f "$TXN" || exit 1
  sync || exit 1
  # Stage cleanup is bounded to a validated, fixed app-owned directory.
  if [ -d "$STAGE" ] && [ ! -L "$STAGE" ] && [ "$(stat -c '%u:%a' "$STAGE")" = 0:700 ]; then
    for f in $FILES backup-path; do rm -f "$STAGE/$f"; done
    rmdir "$STAGE" 2>/dev/null || true
  fi
)
offline_routes
if [ -e "$TXN" ] || [ -L "$TXN" ] || managed_upgrade_lock; then
  if [ -e "$TXN" ] || [ -L "$TXN" ]; then [ -f "$TXN" ] && [ ! -L "$TXN" ] || die "Unsafe interrupted update marker"; fi
  recovery_quiet || die "Interrupted update: VPN routes or processes not safely clear; power-cycle TV"
  if [ -d "$RUN" ]; then
    if [ -e "$RUN/.repair" ] || [ -L "$RUN/.repair" ]; then clear_stale_repair || die "Update recovery already in progress"; fi
    stale_upgrade_lock || die "Interrupted update may still be active; power-cycle TV before recovery"
    # Serialize stale lock retirement; an existing live recovery must win.
    mkdir "$RUN/.repair" 2>/dev/null || die "Update recovery already in progress"
    (RUN="$RUN/.repair"; write_run_identity) || die "Cannot record repair owner"
    OLD_RUN=$(mktemp -d "$BASE/.abandoned-upgrade.XXXXXX") || die "Cannot prepare stale update lock"
    rmdir "$OLD_RUN" && mv "$RUN" "$OLD_RUN" || die "Cannot retire stale update lock"
    # Pre-transaction power loss can leave staged changed binaries. Use only a
    # recorded app-generated basename and never recurse into unknown folders.
    if [ ! -e "$TXN" ] && [ -f "$OLD_RUN/stage" ] && [ ! -L "$OLD_RUN/stage" ]; then
      read -r STAGE_NAME < "$OLD_RUN/stage" || STAGE_NAME=""
      if printf '%s\n' "$STAGE_NAME" | grep -Eq '^\.upgrade\.[A-Za-z0-9]{6}$'; then
        STAGE_DIR="$BASE/$STAGE_NAME"
        if [ -d "$STAGE_DIR" ] && [ ! -L "$STAGE_DIR" ] && [ "$(stat -c '%u:%a' "$STAGE_DIR")" = 0:700 ]; then
          for f in $FILES backup-path; do rm -f "$STAGE_DIR/$f"; done
          rmdir "$STAGE_DIR" 2>/dev/null || true
        fi
      fi
    fi
    for f in pid owner owner.tmp state state.tmp stop txn.tmp backup-pointer.tmp upgrade-managed stage; do rm -f "$OLD_RUN/$f"; done
    rm -f "$OLD_RUN/.repair/pid" "$OLD_RUN/.repair/owner" "$OLD_RUN/.repair/owner.tmp"
    rmdir "$OLD_RUN/.repair" "$OLD_RUN" 2>/dev/null || true
  fi
fi
mkdir "$RUN" 2>/dev/null || die "Stop VPN and server scan first"
cleanup(){
  trap - EXIT INT TERM HUP
  if [ "$CHANGED" = 1 ] && [ "$SUCCESS" = 0 ] && [ -f "$TXN" ]; then
    restore_transaction || printf 'ERROR: rollback incomplete; retry component recovery\n'
  fi
  if [ -n "$W" ]; then
    for f in $FILES backup-path; do rm -f "$W/$f"; done
    rmdir "$W" 2>/dev/null || true
  fi
  # Release the lock by one directory rename: never leave a half-deleted
  # lock if power is interrupted during cleanup.
  DONE_RUN=$(mktemp -d "$BASE/.finished-upgrade.XXXXXX") || return
  if rmdir "$DONE_RUN" && mv "$RUN" "$DONE_RUN"; then
    for f in owner owner.tmp pid state stop txn.tmp backup-pointer.tmp upgrade-managed stage; do rm -f "$DONE_RUN/$f"; done
    rmdir "$DONE_RUN" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
write_run_identity
printf '%s\n' UPGRADING > "$RUN/state"
printf '%s\n' NOVA_JOURNAL_V1 > "$RUN/upgrade-managed"
sync || die "Cannot persist update lock"
offline_routes
if [ -e "$TXN" ]; then recovery_quiet || die "VPN routes or processes remain"; restore_transaction || die "Interrupted update recovery failed; existing backup retained"; fi
for f in xray aether hev controller.sh catalog-tool; do
  [ -f "$BASE/$f" ] && [ ! -L "$BASE/$f" ] && [ -x "$BASE/$f" ] || die "Existing component missing: $f"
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
if [ "$FREE" -lt "$NEED" ]; then
  prune_backups || true
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) die "Cannot determine free space";; esac
fi
[ "$FREE" -ge "$NEED" ] || die "Not enough space: available $((FREE/1024)) MiB, need $(((NEED+1023)/1024)) MiB (includes 40 MiB reserve)"
W=$(mktemp -d "$BASE/.upgrade.XXXXXX") || die "Cannot create staging directory"
printf '%s\n' "${W##*/}" > "$RUN/stage" || die "Cannot record staging directory"
sync || die "Cannot persist staging directory"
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
  [ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.34' ] || die "Version check failed"
  SUCCESS=1; prune_backups || true; printf '%s\n' UPGRADE_OK; exit 0
fi
B=$(mktemp -d "$BASE/backup.XXXXXX") || die "Cannot create backup directory"
for f in xray aether hev catalog-tool controller.sh seed.json; do
  if [ -f "$BASE/$f" ]; then ln "$BASE/$f" "$B/$f" || die "Cannot preserve backup: $f"; fi
done
for f in countries.json personal.json; do
  if [ -f "$BASE/$f" ]; then cp -p "$BASE/$f" "$B/$f" || die "Cannot preserve catalog backup: $f"; fi
done
BACKUP_FILES="xray aether hev catalog-tool controller.sh"
[ ! -f "$B/seed.json" ] || BACKUP_FILES="$BACKUP_FILES seed.json"
(cd "$B" && sha256sum $BACKUP_FILES > backup.sha256) || die "Cannot checksum backup"
backup_verified "$B" || die "Backup verification failed"
printf '%s\n' "$B" > "$W/backup-path" || die "Cannot save backup pointer"
[ ! -e "$RUN/stop" ] || die "Update cancelled"
sync || die "Cannot flush staged upgrade"
[ ! -e "$TXN" ] && [ ! -L "$TXN" ] || die "Existing upgrade marker"
printf '%s %s\n' "${B##*/}" "${W##*/}" > "$RUN/txn.tmp" && mv "$RUN/txn.tmp" "$TXN" || die "Cannot persist upgrade transaction"
CHANGED=1
sync || die "Cannot flush upgrade transaction"
for f in $UPDATE_FILES; do
  mv "$W/$f" "$BASE/$f" || die "Cannot install component: $f"
done
[ "$(/bin/sh "$BASE/controller.sh" version)" = '0.9.34' ] || die "Version check failed"
for f in $FILES; do
  component "$f"; matches "$BASE/$f" "$SUM" || die "Post-install checksum mismatch: $f"
done
sync || die "Cannot flush installed components"
mv "$W/backup-path" "$BASE/private-alpha-backup"
sync || die "Cannot flush backup pointer"
rm -f "$TXN" || die "Cannot clear upgrade transaction"
sync || die "Cannot flush completed upgrade"
SUCCESS=1
prune_backups || true
printf '%s\n' 'UPGRADE_OK'
