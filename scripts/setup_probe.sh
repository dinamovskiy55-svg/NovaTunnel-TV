#!/bin/sh
# State query and explicit safe Stop for installed and fresh TVs.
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
if [ "$(id -u)" != 0 ]; then
  printf '%s\n' 'SETUP_ERROR: Homebrew root service required'; exit 0
fi
if [ -L "$BASE" ]; then
  printf '%s\n' 'SETUP_ERROR: Unsafe installation directory'; exit 0
fi
# The installed controller may be older than this UI. Stop recovery must not
# depend on upgrading that controller first. Never kill a process or delete
# a system route on the basis of an old PID.
pid_predates_boot() (
  [ -f "$RUN/pid" ] && [ ! -L "$RUN/pid" ] || exit 1
  MT=$(stat -c %Y "$RUN/pid" 2>/dev/null) || exit 1
  BT=$(awk '$1=="btime"{print $2}' /proc/stat) || exit 1
  case "$MT:$BT" in *[!0-9:]*|:*|*:) exit 1;; esac
  [ "$MT" -gt 0 ] && [ "$BT" -gt 0 ] && [ "$MT" -lt "$BT" ]
)
upgrade_recovery_needed() (
  if [ ! -e "$BASE/.upgrade-transaction" ] && [ ! -L "$BASE/.upgrade-transaction" ]; then
    [ -f "$RUN/upgrade-managed" ] && [ ! -L "$RUN/upgrade-managed" ] && [ "$(cat "$RUN/upgrade-managed" 2>/dev/null)" = NOVA_JOURNAL_V1 ] || exit 1
  fi
  [ -d "$RUN" ] || exit 0
  [ -f "$RUN/pid" ] && read -r P < "$RUN/pid" || exit 0
  case "$P" in ''|*[!0-9]*) exit 0;; esac
  if ! kill -0 "$P" 2>/dev/null || owner_changed "$P" || pid_predates_boot; then exit 0; fi
  exit 1
)
if [ "$1" = status ] || [ "$1" = snapshot ]; then
  if upgrade_recovery_needed; then
    if [ "$1" = snapshot ]; then printf '%s\n' 'SNAPSHOT|UPGRADE_RECOVERY_REQUIRED' 'TRAFFIC_ERROR'; else echo UPGRADE_RECOVERY_REQUIRED; fi
    exit 0
  fi
fi
recover_stop() (
  fail(){ printf 'ERROR: %s\n' "$*"; exit 0; }
  [ -d "$BASE" ] && [ ! -L "$BASE" ] || fail "unsafe recovery directory"
  [ "$(stat -c '%u:%a' "$BASE" 2>/dev/null)" = 0:700 ] || fail "unsafe recovery directory"
  [ -d "$RUN" ] && [ ! -L "$RUN" ] || fail "invalid worker state"
  OLD_PID=""
  [ ! -L "$RUN/pid" ] && [ ! -L "$RUN/state" ] || fail "invalid worker state"
  if [ -f "$RUN/pid" ]; then
    read -r OLD_PID < "$RUN/pid" || fail "invalid worker state"
    case "$OLD_PID" in ''|*[!0-9]*) fail "invalid worker state";; esac
    [ "$OLD_PID" -gt 1 ] 2>/dev/null || fail "invalid worker state"
  fi
  OLD_STATE=$(cat "$RUN/state" 2>/dev/null || true)
  case "$OLD_STATE" in UPGRADING*) fail "interrupted upgrade requires inspection";;
    INSTALLING*) if [ ! -f "$BASE/.setup-transaction" ]; then
      for F in xray aether hev catalog-tool controller.sh aether-masque.toml seed.json; do
        [ ! -e "$BASE/$F" ] && [ ! -L "$BASE/$F" ] || fail "interrupted legacy installation requires inspection"
      done
    fi;; esac
  abandoned() {
    if [ -n "$OLD_PID" ]; then
      if ! kill -0 "$OLD_PID" 2>/dev/null || owner_changed "$OLD_PID"; then return 0; fi
      pid_predates_boot
    else
      [ ! -e "$RUN/pid" ] && [ ! -L "$RUN/pid" ] && [ ! -e "$RUN/owner" ] || return 1
      [ "${MISSING_STALE:-0}" = 1 ] && return 0
      MT=$(stat -c %Y "$RUN" 2>/dev/null) || return 1
      NOW=$(date +%s)
      case "$MT:$NOW" in *[!0-9:]*|:*|*:) return 1;; esac
      [ "$((NOW-MT))" -ge 30 ]
    fi
  }
  abandoned || fail "worker may still be active; power-cycle TV before recovery"
  [ -n "$OLD_PID" ] || MISSING_STALE=1
  # Serialize recovery while the old session lock continues to block start.
  mkdir "$RUN/.recovery" 2>/dev/null || fail "recovery lock remains; inspect before restart"
  LOCK="$RUN/.recovery"
  trap '[ -z "$LOCK" ] || rmdir "$LOCK" 2>/dev/null || true' EXIT
  trap 'exit 1' INT TERM HUP
  [ "$(cat "$RUN/pid" 2>/dev/null)" = "$OLD_PID" ] && abandoned || fail "worker changed during recovery"
  LINKS=$(ip link show 2>/dev/null) || fail "cannot inspect interfaces"
  if printf '%s\n' "$LINKS" | grep -Eq '^[0-9]+: novatvtest(:|@)'; then fail "VPN interface remains; power-cycle TV before recovery"; fi
  for ROUTE in 0.0.0.0/1 128.0.0.0/1 162.159.198.2/32 162.159.198.1/32; do
    REMAIN=$(ip -4 route show exact "$ROUTE" 2>/dev/null) || fail "cannot inspect routes"
    [ -z "$REMAIN" ] || fail "VPN routes remain; power-cycle TV before recovery"
  done
  if [ -f "$RUN/guard-request" ] || [ -f "$RUN/guard-v6a" ] || [ -f "$RUN/guard-v6b" ]; then
    for ROUTE in ::/1 8000::/1; do
      REMAIN=$(ip -6 route show exact "$ROUTE" 2>/dev/null) || fail "cannot inspect IPv6 routes"
      [ -z "$REMAIN" ] || fail "VPN routes remain; power-cycle TV before recovery"
    done
  fi
  # The worker may have died while its children survived. Check executable
  # identity and exact controller argv; do not guess which PID to kill.
  [ -r /proc/1/stat ] || fail "cannot inspect processes"
  for CMD in readlink tr grep; do command -v "$CMD" >/dev/null 2>&1 || fail "cannot inspect processes"; done
  for PROC in /proc/[0-9]*; do
    [ -d "$PROC" ] || continue
    EXE=$(readlink "$PROC/exe" 2>/dev/null) || EXE=""
    case "$EXE" in "$BASE"/.setup.*/*|"$BASE"/.upgrade.*/*|"$BASE/xray"|"$BASE/aether"|"$BASE/hev"|"$BASE/catalog-tool"|"$BASE/xray (deleted)"|"$BASE/aether (deleted)"|"$BASE/hev (deleted)"|"$BASE/catalog-tool (deleted)") fail "VPN process remains; power-cycle TV before recovery";; esac
    if [ -r "$PROC/cmdline" ] && tr '\000' '\n' < "$PROC/cmdline" 2>/dev/null | grep -Fxq "$BASE/controller.sh"; then fail "VPN controller remains; power-cycle TV before recovery"; fi
  done
  # Rename only the abandoned runtime directory. Keys, installed cores,
  # catalogs, health history and backups all remain in BASE.
  [ ! -L "$BASE/last-state" ] || fail "unsafe session state"
  DEST=$(mktemp -d "$BASE/.recovered.XXXXXX") || fail "cannot allocate recovery directory"
  rmdir "$DEST" || fail "cannot prepare recovery directory"
  printf '%s\n' OFF > "$BASE/last-state" || fail "cannot reset session state"
  mv "$RUN" "$DEST" || fail "cannot clear abandoned session"
  LOCK=""
  rm -rf "$DEST" || true
  if [ "${1:-}" = status ]; then printf '%s\n' 'POWER_RECOVERED'; else printf '%s\n' OFF; fi
)
# First install transaction remains authoritative until all files are committed.
if [ -e "$BASE/.setup-transaction" ] || [ -L "$BASE/.setup-transaction" ]; then
  case "$1" in
    catalog) echo 'SETUP|1'; exit 0;;
    status|snapshot|stop)
      RESULT='SETUP_ERROR: Installation interrupted; press Install VPN to resume'
      if [ -d "$RUN" ]; then
        P=$(cat "$RUN/pid" 2>/dev/null || true)
        case "$P" in ''|*[!0-9]*) P="";; esac
        if [ -n "$P" ] && kill -0 "$P" 2>/dev/null && ! owner_changed "$P" && ! pid_predates_boot; then
          RESULT=$(cat "$RUN/state" 2>/dev/null || echo 'INSTALLING CHECK')
        else
          R=$(recover_stop status)
          case "$R" in POWER_RECOVERED) ;; *) RESULT="SETUP_ERROR: $R";; esac
        fi
      fi
      if [ "$1" = snapshot ]; then printf 'SNAPSHOT|%s\nTRAFFIC_ERROR\n' "$RESULT"; else printf '%s\n' "$RESULT"; fi
      exit 0;;
  esac
fi
if [ -x "$BASE/controller.sh" ] && [ ! -L "$BASE/controller.sh" ]; then
  if [ -d "$RUN" ] && [ ! -e "$RUN/pid" ] && [ ! -L "$RUN/pid" ]; then
    STATE=$(cat "$RUN/state" 2>/dev/null || true)
    MT=$(stat -c %Y "$RUN" 2>/dev/null || echo 0); NOW=$(date +%s)
    case "$MT:$NOW" in *[!0-9:]*|:*|*:) MT="$NOW";; esac
    if [ "$((NOW-MT))" -ge 30 ]; then
      case "$1" in status|stop) recover_stop "$1"; exit 0;; snapshot) printf 'SNAPSHOT|%s\nTRAFFIC_ERROR\n' "$(recover_stop status)"; exit 0;; esac
    fi
    case "$STATE" in ON_IPV4*|CHECKING|DEGRADED*|RECONNECTING*)
      case "$1" in status|stop) echo 'ERROR: worker state incomplete; retry shortly'; exit 0;; snapshot) printf '%s\n' 'SNAPSHOT|ERROR: worker state incomplete; retry shortly' TRAFFIC_ERROR; exit 0;; esac;;
    esac
  fi
  if [ "$1" = snapshot ]; then
    if pid_predates_boot || { [ -f "$RUN/pid" ] && read -r PID < "$RUN/pid" && owner_changed "$PID"; }; then
      printf 'SNAPSHOT|%s\nTRAFFIC_ERROR\n' "$(recover_stop status)"; exit 0
    fi
    CURRENT=$(/bin/sh "$BASE/controller.sh" snapshot)
    case "$CURRENT" in 'SNAPSHOT|ERROR: worker stopped; inspect routes before restart'*)
      printf 'SNAPSHOT|%s\nTRAFFIC_ERROR\n' "$(recover_stop status)";;
      *) printf '%s\n' "$CURRENT";;
    esac
    exit 0
  fi
  if [ "$1" = status ]; then
    if pid_predates_boot || { [ -f "$RUN/pid" ] && read -r PID < "$RUN/pid" && owner_changed "$PID"; }; then recover_stop status; exit 0; fi
    CURRENT=$(/bin/sh "$BASE/controller.sh" status)
    case "$CURRENT" in
      'ERROR: worker stopped; inspect routes before restart') recover_stop status; exit 0;;
    esac
    printf '%s\n' "$CURRENT"
    exit 0
  fi
  if [ "$1" = stop ]; then
    if pid_predates_boot || { [ -f "$RUN/pid" ] && read -r PID < "$RUN/pid" && owner_changed "$PID"; }; then recover_stop; exit 0; fi
    CURRENT=$(/bin/sh "$BASE/controller.sh" status)
    case "$CURRENT" in
      'ERROR: worker stopped; inspect routes before restart'|'ERROR: invalid worker state') recover_stop; exit 0;;
    esac
  fi
  exec /bin/sh "$BASE/controller.sh" "$1"
fi
case "$1" in
catalog)
  printf '%s\n' 'SETUP|1';;
status)
  if [ -d "$RUN" ]; then
    if [ -f "$RUN/pid" ]; then
      read -r PID < "$RUN/pid"
      case "$PID" in ''|*[!0-9]*) printf '%s\n' 'SETUP_ERROR: Invalid installation state'; exit 0;; esac
      if ! kill -0 "$PID" 2>/dev/null || owner_changed "$PID" || pid_predates_boot; then
        R=$(recover_stop status)
        case "$R" in POWER_RECOVERED) echo 'SETUP_ERROR: Installation interrupted; press Install VPN to retry';; *) echo "SETUP_ERROR: $R";; esac
        exit 0
      fi
    fi
    if [ ! -e "$RUN/pid" ]; then
      MT=$(stat -c %Y "$RUN" 2>/dev/null || echo 0); NOW=$(date +%s)
      case "$MT:$NOW" in *[!0-9:]*|:*|*:) MT="$NOW";; esac
      if [ "$((NOW-MT))" -ge 30 ]; then
        R=$(recover_stop status)
        case "$R" in POWER_RECOVERED) echo 'SETUP_ERROR: Installation interrupted; press Install VPN to retry';; *) echo "SETUP_ERROR: $R";; esac
        exit 0
      fi
    fi
    if [ -f "$RUN/state" ]; then cat "$RUN/state"; else printf '%s\n' 'INSTALLING CHECK'; fi
  elif [ -f "$BASE/setup-error" ] && [ ! -L "$BASE/setup-error" ]; then
    printf 'SETUP_ERROR: '; head -c 200 "$BASE/setup-error"; printf '\n'
  else
    printf '%s\n' 'SETUP_REQUIRED'
  fi;;
*) exit 1;;
esac
