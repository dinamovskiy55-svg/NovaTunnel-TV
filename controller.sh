#!/bin/sh
# NovaTunnel TV 0.9.36: bundled upgrades and bounded recovery and route-verified health.
# No boot hooks, no global firewall or DNS changes, no arbitrary command inputs.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
umask 077
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
SELF="$BASE/controller.sh"
PEER=162.159.198.2
ALT_PEER=162.159.198.1
TUN=novatvtest
[ "$(id -u)" = 0 ] || { echo "ERROR: root required"; exit 1; }
[ -d "$BASE" ] || { echo "ERROR: install controller first"; exit 1; }
PUBLIC="$BASE/countries.json"
if [ ! -s "$PUBLIC" ] && [ -s "$BASE/seed.json" ]; then PUBLIC="$BASE/seed.json"; fi
say() { printf '%s\n' "$*" > "$RUN/state.tmp" && mv "$RUN/state.tmp" "$RUN/state"; }
journal() (
  J="$BASE/events.log"
  [ ! -L "$J" ] || exit 0
  MSG=$(printf '%s' "$*" | tr '\r\n' '  ' | head -c 400)
  printf '%s | %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$MSG" >> "$J" || true
)
# Called only by the new session owner, before spawning any journal writers.
compact_journal() (
  J="$BASE/events.log"
  [ -f "$J" ] && [ ! -L "$J" ] || exit 0
  [ "$(wc -c < "$J")" -gt 65536 ] || exit 0
  TMP=$(mktemp "$BASE/.events.XXXXXX") || exit 0
  tail -n 200 "$J" > "$TMP" && mv "$TMP" "$J" || rm -f "$TMP"
)
# Reject malformed, duplicate or ambiguous IPv4 fields.
geo_json() { "$BASE/catalog-tool" geo-json; }
trace_ip() {
  awk -F= '$1=="ip"{n++;v=$2;if(NF!=2)bad=1}
    END{if(n!=1||bad||split(v,a,".")!=4)exit 1;for(i=1;i<=4;i++)if(a[i]!~/^[0-9]+$/||length(a[i])>3||a[i]+0>255||(length(a[i])>1&&a[i]~/^0/))exit 1;if(a[1]+0==0||a[1]+0==127||a[1]+0>=224)exit 1;print v}'
}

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
valid_slot() { case "$1" in 00|[A-Z][A-Z]) return 0;; *) return 1;; esac; }
# Local evidence only: no external traffic outside the tunnel.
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
local_link_state() {
  if [ "$#" -gt 0 ]; then NPATH="$1"; else NPATH=$(network_path) || { echo NO_ROUTE; return; }; fi
  DEV=${NPATH#* }
  CARRIER=""
  if [ -r "/sys/class/net/$DEV/carrier" ]; then read -r CARRIER < "/sys/class/net/$DEV/carrier" 2>/dev/null || CARRIER=""; fi
  if [ "$CARRIER" = 0 ]; then echo DOWN; else echo READY; fi
}
# Shared read-only status path. Preserve the existing worker liveness guard.
read_status() {
  STATUS=OFF
  if [ -d "$RUN" ]; then
    if [ -L "$RUN" ] || [ -L "$RUN/pid" ] || [ -L "$RUN/state" ]; then STATUS="ERROR: invalid worker state"; return; fi
    if [ ! -f "$RUN/pid" ]; then
      # State can precede the detached worker by a few seconds. Never trust ON.
      INITIAL=$(cat "$RUN/state" 2>/dev/null || true)
      AGE=$(stat -c %Y "$RUN" 2>/dev/null || true); NOW=$(date +%s)
      case "$INITIAL" in ON_IPV4*|CHECKING|DEGRADED*|RECONNECTING*) STATUS="ERROR: worker stopped; inspect routes before restart"; return;; esac
      case "$AGE:$NOW" in *[!0-9:]*|:*|*:) STATUS="ERROR: invalid worker state"; return;; esac
      if [ "$((NOW-AGE))" -ge 30 ]; then STATUS="ERROR: worker stopped; inspect routes before restart"; return; fi
    fi
    if [ -f "$RUN/pid" ]; then
      PID=""
      read -r PID < "$RUN/pid" 2>/dev/null || true
      case "$PID" in ''|*[!0-9]*) STATUS="ERROR: invalid worker state"; return;; esac
      [ "$PID" -gt 1 ] 2>/dev/null || { STATUS="ERROR: invalid worker state"; return; }
      if ! kill -0 "$PID" 2>/dev/null; then STATUS="ERROR: worker stopped; inspect routes before restart"; return; fi
      owner_changed "$PID"; OWNER_RESULT=$?
      case "$OWNER_RESULT" in 0) STATUS="ERROR: worker stopped; inspect routes before restart"; return;; 2) STATUS="ERROR: invalid worker state"; return;; esac
    fi
    if [ -f "$RUN/stop" ]; then STATUS=STOP_REQUESTED
    elif [ -f "$RUN/state" ]; then STATUS=""; read -r STATUS < "$RUN/state" 2>/dev/null || true; [ -n "$STATUS" ] || STATUS=STARTING
    else STATUS=STARTING; fi
  elif [ -f "$BASE/last-state" ]; then
    STATUS=""; read -r STATUS < "$BASE/last-state" 2>/dev/null || true; [ -n "$STATUS" ] || STATUS="ERROR: unreadable worker state"
    case "$STATUS" in ON_IPV4*|STOP_REQUESTED|STARTING|CHECKING|DEGRADED*|RECONNECTING*) STATUS="ERROR: worker stopped; inspect routes before restart";; esac
  fi
}

# Optional protection during connection/recovery. Only own exact fallback routes.
# LAN, WARP endpoint exceptions and local DNS may still bypass; not a full kill switch.
guard_add() {
  FAM=$1; DEST=$2; KEY=$3
  CURRENT=$(ip "$FAM" route show exact "$DEST" 2>/dev/null) || return 1
  [ -z "$CURRENT" ] || return 1
  ip "$FAM" route add blackhole "$DEST" proto 242 metric 32765 || return 1
  if ! touch "$RUN/guard-$KEY"; then
    ip "$FAM" route del blackhole "$DEST" proto 242 metric 32765 || true
    return 1
  fi
}
guard_del() {
  FAM=$1; DEST=$2; KEY=$3
  [ -f "$RUN/guard-$KEY" ] || return 0
  CURRENT=$(ip "$FAM" route show exact "$DEST" 2>/dev/null) || return 1
  # The exact protocol/metric identify our route; never delete someone else's route.
  if printf '%s\n' "$CURRENT" | grep -Eq '^blackhole .* proto 242 metric 32765( |$)'; then
    ip "$FAM" route del blackhole "$DEST" proto 242 metric 32765 || return 1
  elif printf '%s\n' "$CURRENT" | grep -Eq '^blackhole .* metric 32765( |$)'; then
    return 1
  fi
  rm -f "$RUN/guard-$KEY"
}
guard_install() {
  guard_add -4 0.0.0.0/1 v4a && guard_add -4 128.0.0.0/1 v4b &&
  guard_add -6 ::/1 v6a && guard_add -6 8000::/1 v6b
}
guard_cleanup() {
  GUARD_FAIL=0
  guard_del -6 8000::/1 v6b || GUARD_FAIL=1
  guard_del -6 ::/1 v6a || GUARD_FAIL=1
  guard_del -4 128.0.0.0/1 v4b || GUARD_FAIL=1
  guard_del -4 0.0.0.0/1 v4a || GUARD_FAIL=1
  [ "$GUARD_FAIL" = 0 ] && rm -f "$RUN/guard-request"
}
route_report() {
  # Local routing evidence only. No DNS queries or external packets.
  for pair in '-4 1.1.1.1' '-6 2606:4700:4700::1111'; do
    set -- $pair
    OUT=$(ip "$1" route get "$2" 2>/dev/null) || OUT=""
    if printf '%s\n' "$OUT" | grep -Eq 'dev novatvtest( |$)'; then RESULT=TUN_ROUTE
    elif [ -z "$OUT" ]; then RESULT=NO_ROUTE_OR_UNAVAILABLE
    else RESULT=POSSIBLE_BYPASS; fi
    printf 'Route %s: %s\n' "$1" "$RESULT"
  done
  DNS_TOTAL=0; DNS_OUTSIDE=0; DNS_UNKNOWN=0
  for NS in $(awk '$1=="nameserver"{print $2}' /etc/resolv.conf 2>/dev/null | head -n 8); do
    DNS_TOTAL=$((DNS_TOTAL+1))
    case "$NS" in
      127.*|::1) DNS_UNKNOWN=$((DNS_UNKNOWN+1)); continue;;
      *[!0-9a-fA-F.:]*) DNS_UNKNOWN=$((DNS_UNKNOWN+1)); continue;;
      *:*) DFAM=-6;; *) DFAM=-4;;
    esac
    DNS_ROUTE=$(ip "$DFAM" route get "$NS" 2>/dev/null) || DNS_ROUTE=""
    case "$DNS_ROUTE" in
      *"dev novatvtest"*) ;;
      "") DNS_UNKNOWN=$((DNS_UNKNOWN+1));;
      *) DNS_OUTSIDE=$((DNS_OUTSIDE+1));;
    esac
  done
  printf 'DNS routes: %s configured, %s outside tunnel, %s unknown (not a leak test)\n' "$DNS_TOTAL" "$DNS_OUTSIDE" "$DNS_UNKNOWN"
  if [ -f "$RUN/guard-request" ]; then echo 'Reconnect guard: requested; check route results'; else echo 'Reconnect guard: off'; fi
}

# A partial component transaction must be repaired before any network mutation.
if [ -e "$BASE/.upgrade-transaction" ] || [ -L "$BASE/.upgrade-transaction" ] || [ -e "$BASE/.setup-transaction" ] || [ -L "$BASE/.setup-transaction" ]; then
  case "${1:-status}" in start|start-long|start-protected|scan|refresh-list|discover-search|discover-add|personal-import|personal-clear|personal-delete|subscription-request|refresh-live)
    echo "ERROR: component recovery required"; exit 0;;
  esac
fi
case "${1:-status}" in
version)
  echo 0.9.36
  exit 0 ;;
catalog)
  echo '00|0'
  echo 'BACKEND|0.9.36'
  echo 'HEALTH|1'
  echo 'LIVE_REFRESH|1'
  echo 'PERSONAL|1'
  echo 'SUBSCRIPTIONS|1'
  echo 'DISCOVERY|1'
  if [ -s "$BASE/personal.json" ]; then "$BASE/catalog-tool" personal-status "$BASE/personal.json" "$BASE/health-v2.tsv"; fi
  if [ -s "$BASE/personal.json" ]; then "$BASE/catalog-tool" personal-count "$BASE/personal.json"; else echo 'PRIVATE|0'; fi
  echo 'DNS|OFF'
  if [ "$PUBLIC" = "$BASE/seed.json" ]; then echo "SEED|1"; fi
  if [ -s "$PUBLIC" ]; then "$BASE/catalog-tool" list "$PUBLIC"; fi
  exit 0 ;;
discover-search|discover-list|discover-add)
  # Only the explicit, fixed public HTTPS source; never scan arbitrary hosts.
  # A separate cache cannot overwrite the main or personal catalog.
  if [ "$1" = discover-list ]; then
    { [ "$#" = 2 ] || [ "$#" = 5 ]; } || { echo 'DISCOVERY|FAILED'; exit 0; }
    case "$2" in ''|*[!0-9]*) echo 'DISCOVERY|FAILED'; exit 0;; esac
    [ "$2" -le 384 ] && [ -s "$BASE/discovery.json" ] || { echo 'DISCOVERY|EMPTY'; exit 0; }
    shift
    "$BASE/catalog-tool" discovery-list "$BASE/discovery.json" "$BASE/personal.json" "$BASE/health-v2.tsv" "$@" || echo 'DISCOVERY|FAILED'
    exit 0
  fi
  mkdir "$RUN" 2>/dev/null || { echo 'DISCOVERY|BUSY'; exit 0; }
  write_run_identity
  say DISCOVERING
  finish_discovery(){ rm -f "$RUN/discovery.txt" "$RUN/discovery.new" "$RUN/personal.new" "$RUN/owner" "$RUN/owner.tmp" "$RUN/pid" "$RUN/state" "$RUN/state.tmp" "$RUN/stop"; rmdir "$RUN" || true; }
  trap finish_discovery EXIT
  trap 'exit 1' INT TERM HUP
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) echo 'DISCOVERY|FAILED'; exit 0;; esac
  [ "$FREE" -ge 38912 ] || { echo 'DISCOVERY|FAILED'; exit 0; }
  if [ "$1" = discover-add ]; then
    [ "$#" = 2 ] && [ -s "$BASE/discovery.json" ] || { echo 'DISCOVERY|FAILED'; exit 0; }
    "$BASE/catalog-tool" discovery-add "$BASE/discovery.json" "$BASE/personal.json" "$RUN/personal.new" "$2" || { echo 'DISCOVERY|FAILED'; exit 0; }
    [ ! -f "$RUN/stop" ] && mv "$RUN/personal.new" "$BASE/personal.json" || { echo 'DISCOVERY|FAILED'; exit 0; }
    echo 'DISCOVERY|ADDED'; exit 0
  fi
  [ "$#" = 1 ] || { echo 'DISCOVERY|FAILED'; exit 0; }
  if curl -q -4fsSL --proto '=https' --proto-redir '=https' --connect-timeout 4 --max-time 12 --max-filesize 2097152 'https://github.com/dinamovskiy55-svg/NovaTunnel-TV/releases/download/homebrew/discovery.txt' -o "$RUN/discovery.txt" &&
     "$BASE/catalog-tool" import "$RUN/discovery.txt" "$RUN/discovery.new" 2097152 >/dev/null &&
     [ ! -f "$RUN/stop" ] && mv "$RUN/discovery.new" "$BASE/discovery.json"; then
    echo 'DISCOVERY|OK'
  else
    echo 'DISCOVERY|CACHED'
  fi
  if [ -s "$BASE/discovery.json" ]; then "$BASE/catalog-tool" discovery-list "$BASE/discovery.json" "$BASE/personal.json" "$BASE/health-v2.tsv" 0 || echo 'DISCOVERY|FAILED'; else echo 'DISCOVERY|EMPTY'; fi
  exit 0 ;;
personal-import|personal-clear|personal-delete)
  # Local, explicit action only; no URL fetch, no command interpolation.
  mkdir "$RUN" 2>/dev/null || { echo 'PERSONAL|BUSY'; exit 0; }
  trap 'rm -f "$RUN/personal.new"; rmdir "$RUN" 2>/dev/null || true' EXIT
  trap 'exit 1' INT TERM HUP
  if [ "$1" = personal-clear ]; then
    [ "$#" = 1 ] || { echo 'PERSONAL|INVALID'; exit 0; }
    rm -f "$BASE/personal.json" || { echo 'PERSONAL|FAILED'; exit 0; }
    echo 'PERSONAL|OK'; exit 0
  fi
  if [ "$1" = personal-delete ]; then
    [ "$#" = 2 ] || { echo 'PERSONAL|INVALID'; exit 0; }
    "$BASE/catalog-tool" personal-delete "$BASE/personal.json" "$RUN/personal.new" "$2" || { echo 'PERSONAL|FAILED'; exit 0; }
    mv "$RUN/personal.new" "$BASE/personal.json" || { echo 'PERSONAL|FAILED'; exit 0; }
    echo 'PERSONAL|OK'; exit 0
  fi
  [ "$#" = 2 ] || { echo 'PERSONAL|INVALID'; exit 0; }
  TOKEN="$2"
  [ -n "$TOKEN" ] && [ "$(printf '%s' "$TOKEN" | wc -c)" -le 16384 ] || { echo 'PERSONAL|INVALID'; exit 0; }
  case "$TOKEN" in *[!0-9a-f]*) echo 'PERSONAL|INVALID'; exit 0;; esac
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) echo 'PERSONAL|FAILED'; exit 0;; esac
  [ "$FREE" -ge 34816 ] || { echo 'PERSONAL|FAILED'; exit 0; }
  "$BASE/catalog-tool" personal-import "$TOKEN" "$RUN/personal.new" >/dev/null 2>&1 || { echo 'PERSONAL|INVALID'; exit 0; }
  mv "$RUN/personal.new" "$BASE/personal.json" || { echo 'PERSONAL|FAILED'; exit 0; }
  echo 'PERSONAL|OK'
  exit 0 ;;
diagnostics)
  printf 'Controller: 0.9.36\nArchitecture: %s\n' "$(uname -m)"
  DNET=$(network_path 2>/dev/null) || DNET=""
  if [ -n "$DNET" ]; then DSTATE=$(local_link_state "$DNET"); else DSTATE=NO_ROUTE; fi
  printf 'LAN/Wi-Fi state: %s\n' "$DSTATE"
  printf 'IPv4 gateway/interface: %s\n' "${DNET:-unavailable}"
  awk '$1=="MemAvailable:" && $2 ~ /^[0-9]+$/ {printf "Available RAM: %.0f MiB\n",$2/1024}' /proc/meminfo
  df -Pk "$BASE" | awk 'END{if($4 ~ /^[0-9]+$/)printf "Available storage: %.0f MiB\n",$4/1024}'
  BACKUPS=0
  for D in "$BASE"/backup.??????; do
    [ -d "$D" ] && [ ! -L "$D" ] || continue
    printf '%s\n' "${D##*/}" | grep -Eq '^backup\.[A-Za-z0-9]{6}$' || continue
    BACKUPS=$((BACKUPS+1))
  done
  printf 'Backup directories: %s (retention: two recognized copies)\n' "$BACKUPS"
  if [ "$PUBLIC" = "$BASE/seed.json" ]; then echo "Catalog: bundled public seed"; elif [ -s "$PUBLIC" ]; then echo "Catalog: cached public list"; else echo "Catalog: unavailable"; fi
  for f in xray aether hev catalog-tool; do
    if [ -x "$BASE/$f" ] && [ ! -L "$BASE/$f" ]; then printf '%s: present\n' "$f"; else printf '%s: missing or unsafe\n' "$f"; fi
  done
  if [ -f "$BASE/hev.yml" ] && [ ! -L "$BASE/hev.yml" ]; then
    awk '$1=="mtu:" || $1=="tcp-buffer-size:" || $1=="udp-recv-buffer-size:" || $1=="task-stack-size:" {print "HEV " $1 " " $2}' "$BASE/hev.yml"
  fi
  if [ -d "$RUN" ]; then echo "Session lock: active"; echo "Core version probe: disconnect VPN first"; else
    echo "Session lock: idle"
    if [ -x "$BASE/xray" ] && [ ! -L "$BASE/xray" ]; then "$BASE/xray" version 2>/dev/null | head -n 1 | cut -c 1-160; fi
    if [ -x "$BASE/aether" ] && [ ! -L "$BASE/aether" ]; then "$BASE/aether" --version 2>/dev/null | head -n 1 | cut -c 1-160; fi
  fi
  # Explicit diagnostics only: inspect own executable identities, never log relay
  # arguments, credentials, or unrelated processes. RSS and cumulative CPU ticks
  # are raw observations, not guessed instantaneous utilization percentages.
  for PROC in /proc/[0-9]*; do
    EXE=$(readlink "$PROC/exe" 2>/dev/null) || continue
    case "$EXE" in "$BASE/xray"|"$BASE/aether"|"$BASE/hev")
      CORE=${EXE##*/}; RSS=$(awk '$1=="VmRSS:"{print $2;exit}' "$PROC/status" 2>/dev/null)
      TICKS=$(awk '{sub(/^.*\) /,"");if(NF>=13)print $12+$13}' "$PROC/stat" 2>/dev/null)
      case "$RSS:$TICKS" in *[!0-9:]*|:*|*:) ;; *) printf 'Core %s: RSS %s KiB, CPU ticks %s\n' "$CORE" "$RSS" "$TICKS";; esac;;
    esac
  done
  echo 'Bundled HEV: 2.21.0 (installed binary version not independently queried)'
  route_report
  echo 'IPv4 tunnel; optional route guard. LAN/DNS/peer bypass may remain.'
  exit 0 ;;
history)
  if [ -f "$BASE/events.log" ]; then tail -n 20 "$BASE/events.log"; else echo 'No connection events yet'; fi
  exit 0 ;;
dns)
  echo 'ERROR: custom DNS disabled for compatibility'
  exit 0 ;;
next)
  echo 'ERROR: disconnect and choose a server manually'
  exit 0 ;;
health)
  SLOT="${2:-}"
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || { echo "ERROR: choose country"; exit 0; }
  LIST="$PUBLIC"; [ "$SLOT" != ZZ ] || LIST="$BASE/personal.json"
  [ -s "$LIST" ] || { echo "ERROR: catalog missing"; exit 0; }
  OFFSET="${3:-0}"
  case "$OFFSET" in ''|*[!0-9]*) echo "ERROR: invalid list page"; exit 0;; esac
  [ "$OFFSET" -le 20000 ] || { echo "ERROR: invalid list page"; exit 0; }
  "$BASE/catalog-tool" health "$LIST" "$SLOT" "$BASE/health-v2.tsv" "$OFFSET" || echo "ERROR: health list unavailable"
  exit 0 ;;
scan)
  SLOT="${2:-}"
  SCAN_MODE="${3:-mixed}"
  case "$SCAN_MODE" in mixed|quick|speed|full|personal|personal-auto|discovery) ;; *) echo "ERROR: invalid scan mode"; exit 0;; esac
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || { echo "ERROR: choose country"; exit 0; }
  if [ "$SCAN_MODE" = discovery ]; then [ "$SLOT" != ZZ ] && [ -s "$BASE/discovery.json" ] || { echo "ERROR: discovery catalog missing or country not selected"; exit 0; }; elif [ "$SLOT" = ZZ ]; then { [ "$SCAN_MODE" = personal ] || [ "$SCAN_MODE" = personal-auto ]; } && [ -s "$BASE/personal.json" ] || { echo "ERROR: personal catalog missing"; exit 0; }; else [ "$SCAN_MODE" != personal ] && [ "$SCAN_MODE" != personal-auto ] && [ -s "$PUBLIC" ] || { echo "ERROR: catalog missing"; exit 0; }; fi
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop VPN first"; exit 0; fi
  say "SCANNING $SLOT 0 0"
  nohup /bin/sh "$SELF" scan-worker "$SLOT" "$SCAN_MODE" </dev/null > "$RUN/worker.log" 2>&1 &
  echo "SCANNING $SLOT 0 0"
  exit 0 ;;
prune)
  echo 'ERROR: destructive pruning disabled; use display filter'
  exit 0 ;;
scan-worker)
  [ -d "$RUN" ] || exit 1
  SLOT="${2:-}"
  SCAN_MODE="${3:-mixed}"
  case "$SCAN_MODE" in mixed|quick|speed|full|personal|personal-auto|discovery) ;; *) exit 1;; esac
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || exit 1
  if [ "$SLOT" = ZZ ]; then { [ "$SCAN_MODE" = personal ] || [ "$SCAN_MODE" = personal-auto ]; } || exit 1; else [ "$SCAN_MODE" != personal ] && [ "$SCAN_MODE" != personal-auto ] || exit 1; fi
  write_run_identity; compact_journal ;;
subscription-request)
  [ "$#" = 2 ] || { echo 'SUB|INVALID'; exit 0; }
  S=$(/bin/sh "$SELF" status)
  # Never replace the personal pool while that pool itself is in use.
  case "$S" in 'ON_IPV4 U'*' ZZ '*) echo 'SUB|UNAVAILABLE'; exit 0;; 'ON_IPV4 U'*) ;; *) echo 'SUB|UNAVAILABLE'; exit 0;; esac
  [ -s "$RUN/healthy-since" ] && [ ! -f "$RUN/stop" ] || { echo 'SUB|UNAVAILABLE'; exit 0; }
  case "$2" in ''|*[!0-9a-f]*) echo 'SUB|INVALID'; exit 0;; esac
  [ "${#2}" -le 4096 ] || { echo 'SUB|INVALID'; exit 0; }
  if [ -f "$RUN/sub-request" ] || [ "$(cat "$RUN/sub-state" 2>/dev/null)" = RUNNING ]; then echo 'SUB|RUNNING'; exit 0; fi
  URL=$("$BASE/catalog-tool" subscription-url "$2" 2>/dev/null) || { echo 'SUB|INVALID'; exit 0; }
  (set -C; printf '%s\n' "$URL" > "$RUN/sub-request") 2>/dev/null || { echo 'SUB|UNAVAILABLE'; exit 0; }
  echo 'SUB|QUEUED'
  exit 0 ;;
subscription-status)
  if [ -f "$RUN/sub-request" ]; then echo 'SUB|QUEUED'; exit 0; fi
  SUB=$(cat "$RUN/sub-state" 2>/dev/null) || SUB=IDLE
  case "$SUB" in RUNNING|OK|FAILED|CANCELLED) ;; *) SUB=IDLE;; esac
  printf 'SUB|%s\n' "$SUB"
  exit 0 ;;
refresh-live)
  S=$(/bin/sh "$SELF" status)
  case "$S" in 'ON_IPV4 U'*) ;; *) echo 'LIVE|UNAVAILABLE'; exit 0;; esac
  [ -s "$RUN/healthy-since" ] && [ ! -f "$RUN/stop" ] || { echo 'LIVE|UNAVAILABLE'; exit 0; }
  if [ -f "$RUN/live-request" ] || [ "$(cat "$RUN/live-state" 2>/dev/null)" = RUNNING ]; then echo 'LIVE|RUNNING'; exit 0; fi
  touch "$RUN/live-request" || { echo 'LIVE|UNAVAILABLE'; exit 0; }
  echo 'LIVE|QUEUED'
  exit 0 ;;
refresh-live-status)
  if [ -f "$RUN/live-request" ]; then echo 'LIVE|QUEUED'; exit 0; fi
  LIVE=$(cat "$RUN/live-state" 2>/dev/null) || LIVE=IDLE
  case "$LIVE" in RUNNING|OK|FAILED|CANCELLED) ;; *) LIVE=IDLE;; esac
  printf 'LIVE|%s\n' "$LIVE"
  exit 0 ;;
refresh-list)
  [ -x "$BASE/catalog-tool" ] || { echo "ERROR: catalog helper missing"; exit 0; }
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop VPN first"; exit 0; fi
  say REFRESHING
  nohup /bin/sh "$SELF" refresh-worker </dev/null > "$RUN/worker.log" 2>&1 &
  echo REFRESHING
  exit 0 ;;
refresh-worker)
  [ -d "$RUN" ] || exit 1
  write_run_identity
  compact_journal
  RESULT="ERROR: list download or parse failed"
  finish_refresh() {
    printf '%s\n' "$RESULT" > "$BASE/last-state"
    rm -f "$RUN/links.txt" "$RUN/countries.new" "$RUN/owner" "$RUN/owner.tmp" "$RUN/pid" "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log"
    rmdir "$RUN" || true
  }
  trap finish_refresh EXIT
  trap 'exit 1' INT TERM HUP
  cd "$BASE" || exit 1
  # Bound both raw download and generated catalog while preserving 32 MiB.
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) RESULT="ERROR: cannot determine catalog free space"; exit 1;; esac
  if [ "$FREE" -lt 34816 ]; then RESULT="ERROR: catalog needs more free space (available $((FREE/1024)) MiB); WARP-only remains available"; exit 1; fi
  RAW_K=$(((FREE-33792)/3))
  [ "$RAW_K" -le 16384 ] || RAW_K=16384
  curl -4fsSL --proto '=https' --proto-redir '=https' --max-time 60 --max-filesize "$((RAW_K*1024))" 'https://raw.githubusercontent.com/justVisiting992/xray-Config-Collector/main/mixed_iran.txt' -o "$RUN/links.txt" || { RESULT="ERROR: list download failed or exceeds available space"; exit 1; }
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) RESULT="ERROR: cannot determine catalog free space"; exit 1;; esac
  if [ "$FREE" -le 33792 ]; then RESULT="ERROR: not enough space to save catalog"; exit 1; fi
  OUT_K=$((FREE-33792))
  [ "$OUT_K" -le 32768 ] || OUT_K=32768
  "$BASE/catalog-tool" import "$RUN/links.txt" "$RUN/countries.new" "$((OUT_K*1024))" || { RESULT="ERROR: catalog invalid or exceeds available space"; exit 1; }
  [ ! -f "$RUN/stop" ] || { RESULT=OFF; exit 0; }
  mv "$RUN/countries.new" "$BASE/countries.json" || exit 1
  RESULT=OFF
  exit 0 ;;
cancel-measure)
  if [ -d "$BASE/.speed-lock" ]; then touch "$BASE/.speed-lock/cancel" || true; fi
  echo MEASURE_CANCELLED
  exit 0 ;;
net-test)
  # Explicit user-triggered measurements through the verified SOCKS path.
  # No automatic downloads/uploads and no direct-network fallback.
  MODE="${2:-}"
  case "$MODE" in latency|upload) ;; *) echo 'NET_TEST_ERROR: invalid mode'; exit 0;; esac
  BEFORE=$(/bin/sh "$SELF" status)
  case "$BEFORE" in ON_IPV4\ *) ;; *) echo 'NET_TEST_ERROR: VPN is not verified'; exit 0;; esac
  SESSION=$(cat "$RUN/healthy-since" 2>/dev/null) || { echo 'NET_TEST_ERROR: session unavailable'; exit 0; }
  case "$SESSION" in ''|*[!0-9]*) echo 'NET_TEST_ERROR: session unavailable'; exit 0;; esac
  SIGNATURE=$(printf '%s\n' "$BEFORE" | cut -d' ' -f3-7)
  test_same_session(){
    [ ! -f "$RUN/stop" ] && [ "$SESSION" = "$(cat "$RUN/healthy-since" 2>/dev/null)" ] || return 1
    AFTER=$(/bin/sh "$SELF" status)
    case "$AFTER" in ON_IPV4\ *) ;; *) return 1;; esac
    [ "$SIGNATURE" = "$(printf '%s\n' "$AFTER" | cut -d' ' -f3-7)" ]
  }
  LOCK="$BASE/.speed-lock"
  mkdir "$LOCK" 2>/dev/null || { echo 'NET_TEST_ERROR: measurement already active'; exit 0; }
  TMP=""; TEST_PID=""
  finish_net_test(){
    trap - EXIT INT TERM HUP
    if [ -n "$TEST_PID" ]; then kill "$TEST_PID" 2>/dev/null || true; wait "$TEST_PID" 2>/dev/null || true; fi
    if [ -n "$TMP" ]; then rm -f "$TMP/payload"; rmdir "$TMP" 2>/dev/null || true; fi
    rm -f "$LOCK/cancel" "$LOCK/response"
    rmdir "$LOCK" 2>/dev/null || true
  }
  trap finish_net_test EXIT
  trap 'exit 1' INT TERM HUP
  measure_curl(){
    curl "$@" > "$LOCK/response" 2>/dev/null &
    TEST_PID=$!
    while kill -0 "$TEST_PID" 2>/dev/null; do
      if [ -f "$LOCK/cancel" ]; then
        kill "$TEST_PID" 2>/dev/null || true; wait "$TEST_PID" 2>/dev/null || true
        TEST_PID=""; return 1
      fi
      sleep 0.2
    done
    if wait "$TEST_PID"; then RC=0; else RC=1; fi
    TEST_PID=""
    return "$RC"
  }
  if [ "$MODE" = latency ]; then
    N=0; VALUES=""
    while [ "$N" -lt 3 ]; do
      test_same_session || { echo 'NET_TEST_ERROR: connection changed'; exit 0; }
      V=""; if measure_curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --connect-timeout 3 --max-time 4 --max-filesize 1 -o /dev/null -w '%{http_code} %{size_download} %{time_starttransfer}\n' 'https://speed.cloudflare.com/__down?bytes=1'; then V=$(cat "$LOCK/response"); fi
    [ ! -f "$LOCK/cancel" ] || { echo "NET_TEST_ERROR: cancelled"; exit 0; }
      MS=$(printf '%s\n' "$V" | awk 'NF==3 && $1==200 && $2==1 && $3~/^[0-9]+[.][0-9]+$/ && $3>0 && $3<=4 {printf "%.0f",$3*1000}')
      case "$MS" in ''|*[!0-9]*) ;; *) VALUES="$VALUES $MS";; esac
      N=$((N+1))
    done
    test_same_session || { echo 'NET_TEST_ERROR: connection changed'; exit 0; }
    printf '%s\n' "$VALUES" | awk '{n=NF;if(!n){print "NET_TEST_ERROR: no HTTPS response";exit};lo=$1;hi=$1;sum=0;for(i=1;i<=n;i++){v=$i;sum+=v;if(v<lo)lo=v;if(v>hi)hi=v};printf "LATENCY|%d|%d|%d|%d\n",int(sum/n+0.5),lo,hi,n}'
  else
    TMP=$(mktemp -d "$LOCK/result.XXXXXX") || { echo 'NET_TEST_ERROR: temporary storage unavailable'; exit 0; }
    # Synthetic payload only; no user's files or application traffic.
    dd if=/dev/zero of="$TMP/payload" bs=1000000 count=5 2>/dev/null || { echo 'NET_TEST_ERROR: payload unavailable'; exit 0; }
    test_same_session || { echo 'NET_TEST_ERROR: connection changed'; exit 0; }
    V=""; if measure_curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --connect-timeout 4 --max-time 15 --max-filesize 65536 -H 'Content-Type: application/octet-stream' -H 'Expect:' --data-binary "@$TMP/payload" -o /dev/null -w '%{http_code} %{size_upload} %{time_total}\n' 'https://speed.cloudflare.com/__up?bytes=5000000'; then V=$(cat "$LOCK/response"); fi
    [ ! -f "$LOCK/cancel" ] || { echo "NET_TEST_ERROR: cancelled"; exit 0; }
    test_same_session || { echo 'NET_TEST_ERROR: connection changed'; exit 0; }
    RATE=$(printf '%s\n' "$V" | awk 'NF==3 && $1>=200 && $1<300 && $2==5000000 && $3~/^[0-9]+[.][0-9]+$/ && $3>0 {n=int($2*8/$3/100000+0.5);if(n>0&&n<=100000)print n}')
    [ -n "$RATE" ] || { echo 'NET_TEST_ERROR: upload incomplete or timed out'; exit 0; }
    printf 'UPLOAD|%s|5\n' "$RATE"
  fi
  exit 0 ;;
speed)
  # Explicit bounded parallel transfers; never fall back to a direct connection.
  MODE="${2:-full}"
  case "$MODE" in quick) STREAMS=2; BYTES=2500000;; full) STREAMS=4; BYTES=5000000;; *) echo "SPEED_ERROR: invalid mode"; exit 0;; esac
  BEFORE=$(/bin/sh "$SELF" status)
  case "$BEFORE" in ON_IPV4\ *) ;; *) echo "SPEED_ERROR: VPN is not verified"; exit 0;; esac
  SESSION=$(cat "$RUN/healthy-since" 2>/dev/null) || { echo "SPEED_ERROR: session unavailable"; exit 0; }
  case "$SESSION" in ''|*[!0-9]*) echo "SPEED_ERROR: session unavailable"; exit 0;; esac
  KEY=$(printf '%s\n' "$BEFORE" | awk 'NF==7 || (NF==8 && $8=="P") {print $7}')
  printf '%s\n' "$KEY" | grep -Eq '^([0-9a-f]{10}|-)$' || { echo "SPEED_ERROR: relay unavailable"; exit 0; }
  LOCK="$BASE/.speed-lock"
  mkdir "$LOCK" 2>/dev/null || { echo "SPEED_ERROR: another measurement is active"; exit 0; }
  TMP=""; PIDS=""
  finish_speed(){
    trap - EXIT INT TERM HUP
    for p in $PIDS; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
    if [ -n "$TMP" ]; then rm -f "$TMP"/result-*; rmdir "$TMP" 2>/dev/null || true; fi
    rm -f "$LOCK/cancel"
    rmdir "$LOCK" 2>/dev/null || true
  }
  trap finish_speed EXIT
  trap 'exit 1' INT TERM HUP
  TMP=$(mktemp -d "$LOCK/result.XXXXXX") || { echo "SPEED_ERROR: temporary storage unavailable"; exit 0; }
  clock_cs(){ awk 'NR==1 && $1 ~ /^[0-9]+[.][0-9]+$/ {printf "%.0f\n",$1*100}' /proc/uptime; }
  START=$(clock_cs)
  case "$START" in ''|*[!0-9]*) echo "SPEED_ERROR: timer unavailable"; exit 0;; esac
  I=1
  while [ "$I" -le "$STREAMS" ]; do
    curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --proto '=https' --max-time 15 --max-filesize "$BYTES" -H 'Cache-Control: no-cache' -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' "https://speed.cloudflare.com/__down?bytes=$BYTES" > "$TMP/result-$I" 2>/dev/null &
    PIDS="$PIDS $!"
    I=$((I+1))
  done
  FAILED=0
  for p in $PIDS; do
    while kill -0 "$p" 2>/dev/null; do
      [ ! -f "$LOCK/cancel" ] || { echo "SPEED_ERROR: cancelled"; exit 0; }
      sleep 0.2
    done
    wait "$p" || FAILED=1
  done
  [ ! -f "$LOCK/cancel" ] || { echo "SPEED_ERROR: cancelled"; exit 0; }
  PIDS=""
  END=$(clock_cs)
  case "$END" in ''|*[!0-9]*) echo "SPEED_ERROR: timer unavailable"; exit 0;; esac
  AFTER=$(/bin/sh "$SELF" status)
  case "$AFTER" in ON_IPV4\ *) ;; *) echo "SPEED_ERROR: connection changed"; exit 0;; esac
  [ "$SESSION" = "$(cat "$RUN/healthy-since" 2>/dev/null)" ] && [ "$(printf '%s\n' "$BEFORE" | cut -d' ' -f3-7)" = "$(printf '%s\n' "$AFTER" | cut -d' ' -f3-7)" ] || { echo "SPEED_ERROR: connection changed"; exit 0; }
  [ "$FAILED" = 0 ] || { echo "SPEED_ERROR: download incomplete or timed out"; exit 0; }
  # Aggregate bytes divided by elapsed wall time, not the sum of individual rates.
  # All streams must return HTTP 200 and their entire expected payload.
  RATE=$(awk -v bytes="$BYTES" -v streams="$STREAMS" -v elapsed="$((END-START))" 'NF==3 && $1==200 && $2==bytes && $3>0 {ok++; total+=$2} END {if(NR==streams&&ok==streams&&elapsed>0){n=int(total*8/elapsed/1000+0.5);if(n>0&&n<=100000) print n}}' "$TMP"/result-*)
  [ -n "$RATE" ] || { echo "SPEED_ERROR: invalid response"; exit 0; }
  printf 'SPEED|%s|%s|%s|%s\n' "$KEY" "$RATE" "$STREAMS" "$((STREAMS*BYTES/1000000))"
  exit 0 ;;
traffic|snapshot)
  read_status
  case "$STATUS" in ON_IPV4\ *) ;;
    *) [ "$1" != snapshot ] || printf 'SNAPSHOT|%s\n' "$STATUS"; echo 'TRAFFIC_ERROR'; exit 0;;
  esac
  RX=""; TX=""; VALID=1
  if ! read -r RX < "/sys/class/net/$TUN/statistics/rx_bytes" 2>/dev/null || ! read -r TX < "/sys/class/net/$TUN/statistics/tx_bytes" 2>/dev/null; then VALID=0; fi
  case "$RX:$TX" in *[!0-9:]*|:*|*:) VALID=0;; esac
  # If the worker changed state during the local sample, don't attach the
  # counters to the previous status. The next sample can resume cleanly.
  if [ "$1" = snapshot ]; then
    CHECK=""; read -r CHECK < "$RUN/state" 2>/dev/null || true
    if [ -f "$RUN/stop" ]; then STATUS=STOP_REQUESTED; VALID=0
    elif [ "$CHECK" != "$STATUS" ]; then
      read_status; VALID=0
    fi
    printf 'SNAPSHOT|%s\n' "$STATUS"
  fi
  if [ "$VALID" = 1 ]; then printf 'TRAFFIC|%s|%s\n' "$RX" "$TX"; else echo TRAFFIC_ERROR; fi
  exit 0 ;;
status)
  read_status
  printf '%s\n' "$STATUS"
  exit 0 ;;
stop)
  if [ -d "$RUN" ]; then
    [ ! -d "$BASE/.speed-lock" ] || touch "$BASE/.speed-lock/cancel" 2>/dev/null || true
    touch "$RUN/stop"; echo "STOP_REQUESTED"
  else
    if ip link show "$TUN" >/dev/null 2>&1 || [ -n "$(ip -4 route show exact 0.0.0.0/1)" ] || [ -n "$(ip -4 route show exact 128.0.0.0/1)" ] || [ -n "$(ip -4 route show exact "$PEER/32")" ] || [ -n "$(ip -4 route show exact "$ALT_PEER/32")" ]; then
      echo "ERROR: inspect remaining routes through SSH"
    else
      rm -f "$BASE/last-state"
      echo "OFF"
    fi
  fi
  exit 0 ;;
start|start-long|start-protected)
  LEASE=120
  [ "$1" = start ] || LEASE=0
  SLOT="${2:-00}"
  PIN="${3:-}"
  valid_slot "$SLOT" || { echo "ERROR: invalid server slot"; exit 0; }
  if [ "$SLOT" = 00 ]; then
    [ -z "$PIN" ] || { echo "ERROR: invalid manual selection"; exit 0; }
  else
    [ "$SLOT" != AA ] && [ "$LEASE" = 0 ] || { echo "ERROR: choose a country"; exit 0; }
    if [ -n "$PIN" ]; then printf '%s\n' "$PIN" | grep -Eq '^[0-9a-f]{10}$' || { echo "ERROR: invalid manual selection"; exit 0; }; fi
  fi
  if [ "$SLOT" = ZZ ]; then
    [ -s "$BASE/personal.json" ] || { echo "ERROR: personal catalog missing"; exit 0; }
  elif [ "$SLOT" != 00 ] && [ ! -s "$PUBLIC" ]; then echo "ERROR: server missing"; exit 0; fi
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop or inspect current session"; exit 0; fi
  if [ -n "$PIN" ]; then
    printf '%s\n' "$PIN" > "$RUN/pin" || { rm -f "$RUN/pin"; rmdir "$RUN"; echo "ERROR: cannot save selection"; exit 0; }
  fi
  if [ "$1" = start-protected ]; then
    touch "$RUN/guard-request" || { rm -f "$RUN/pin"; rmdir "$RUN"; echo "ERROR: cannot save guard request"; exit 0; }
  fi
  say STARTING
  if [ "$LEASE" = 0 ]; then
    nohup /bin/sh "$SELF" supervisor "$SLOT" </dev/null > "$RUN/worker.log" 2>&1 &
  else
    nohup /bin/sh "$SELF" worker "$LEASE" "$SLOT" </dev/null > "$RUN/worker.log" 2>&1 &
  fi
  echo STARTING
  exit 0 ;;
supervisor)
  [ -d "$RUN" ] || exit 1
  SLOT="$2"
  valid_slot "$SLOT" || exit 1
  write_run_identity
  compact_journal
  RESULT="ERROR: recovery supervisor stopped"
  POWER_WATCH=""
  finish_supervisor() {
    if [ -n "$POWER_WATCH" ]; then kill "$POWER_WATCH" 2>/dev/null || true; wait "$POWER_WATCH" 2>/dev/null || true; POWER_WATCH=""; fi
    if [ -f "$RUN/guard-request" ]; then guard_cleanup || RESULT="ERROR: guard cleanup failed; power-cycle TV"; fi
    # Only close our own UI after a power-triggered, successful network cleanup.
    if [ -f "$RUN/power-off" ] && [ "$RESULT" = OFF ]; then
      journal "TV_POWER_OFF"
      if [ "$(cat "$RUN/power-off" 2>/dev/null)" = TV_POWER_OFF ]; then
        "$BASE/catalog-tool" power-close >/dev/null 2>&1 || journal "TV_POWER_CLOSE_UNCONFIRMED"
      fi
    fi
    rm -f "$RUN/power-off" "$RUN/auto-offset"
    journal "SESSION_END $RESULT"
    printf '%s\n' "$RESULT" > "$BASE/last-state"
    rm -f "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log" "$RUN/owner" "$RUN/owner.tmp" "$RUN/pid" "$RUN/session-result" "$RUN/healthy-since" "$RUN/avoid" "$RUN/last-failed" "$RUN/pin" "$RUN/next" "$RUN/recent.tmp" "$RUN/live-request" "$RUN/live-state" "$RUN/live-links" "$RUN/live-catalog" "$RUN/entry-avoid" "$RUN/entry-last.tmp" "$RUN/sub-request" "$RUN/sub-state" "$RUN/sub-body" "$RUN/sub-new" "$RUN/sub-http"
    rmdir "$RUN" || true
  }
  trap finish_supervisor EXIT
  trap 'touch "$RUN/stop"' INT TERM HUP
  if [ -f "$RUN/guard-request" ]; then
    guard_install || { RESULT="ERROR: route guard unavailable; disable it or power-cycle TV"; exit 0; }
    journal "ROUTE_GUARD_ENABLED"
  fi
  # One read-only event subscription for the lifetime of the VPN supervisor.
  # The worker and its route cleanup remain independent of the GUI.
  if [ -x "$BASE/catalog-tool" ]; then
    "$BASE/catalog-tool" power-watch "$RUN" >/dev/null 2>&1 &
    POWER_WATCH=$!
  fi
  RETRIES=0
  while :; do
    if [ -f "$RUN/stop" ]; then RESULT=OFF; break; fi
    rm -f "$RUN/session-result" "$RUN/healthy-since" "$RUN/last-failed"
    /bin/sh "$SELF" worker 0 "$SLOT" supervised &
    CHILD=$!
    # Signal-interrupted waits must not release the session lock early.
    while kill -0 "$CHILD" 2>/dev/null; do wait "$CHILD" 2>/dev/null || true; done
    wait "$CHILD" 2>/dev/null || true
    if [ ! -s "$RUN/session-result" ]; then RESULT="ERROR: worker ended without cleanup; inspect routes"; break; fi
    read -r RESULT < "$RUN/session-result"
    case "$RESULT" in
      "RETRY: "*) ;;
      *) break;;
    esac
    journal "RECOVERY $RESULT"
    # If the physical link or default route disappeared, wait without
    # accusing relays or sending a direct external network probe.
    LINK=$(local_link_state)
    case "$LINK" in DOWN|NO_ROUTE)
      WAIT_NET=60
      journal "LOCAL_NETWORK_WAIT $LINK"
      say "LINK_WAIT $LINK"
      while [ "$WAIT_NET" -gt 0 ] && [ ! -f "$RUN/stop" ]; do
        sleep 1
        LINK=$(local_link_state)
        case "$LINK" in DOWN|NO_ROUTE) ;; *) break;; esac
        WAIT_NET=$((WAIT_NET-1))
      done
      if [ -f "$RUN/stop" ]; then RESULT=OFF; break; fi
      case "$LINK" in DOWN|NO_ROUTE) RESULT="ERROR: local network unavailable"; break;; esac
      say "RECONNECTING 1 3"
      ;;
    esac
    # Worker finished network cleanup before requesting a retry.
    if [ -f "$RUN/stop" ]; then RESULT=OFF; break; fi
    if [ -s "$RUN/healthy-since" ]; then
      read -r SINCE < "$RUN/healthy-since"
      NOW=$(awk '{print int($1)}' /proc/uptime)
      case "$NOW:$SINCE" in *[!0-9:]*|:*|*:) ;; *) if [ "$((NOW-SINCE))" -ge 300 ]; then RETRIES=0; rm -f "$RUN/avoid"; if [ -s "$RUN/last-failed" ]; then cp "$RUN/last-failed" "$RUN/avoid"; fi; fi;; esac
    fi
    if [ "$RESULT" = "RETRY: next requested" ]; then
      RETRIES=0
      say "RECONNECTING 1 3"
      continue
    fi
    RETRIES=$((RETRIES+1))
    if [ "$RETRIES" -gt 3 ]; then if [ -f "$RUN/pin" ]; then RESULT="ERROR: selected server unavailable; choose another"; elif [ "$RESULT" = "RETRY: country exits unavailable" ]; then RESULT="ERROR: country exits unavailable"; else RESULT="ERROR: automatic reconnect exhausted"; fi; break; fi
    case "$RETRIES" in 1) DELAY=3;; 2) DELAY=10;; *) DELAY=20;; esac
    say "RECONNECTING $RETRIES 3"
    while [ "$DELAY" -gt 0 ] && [ ! -f "$RUN/stop" ]; do sleep 1; DELAY=$((DELAY-1)); done
  done
  exit 0 ;;
worker)
  LEASE="${2:-120}"
  case "$LEASE" in 120|0) ;; *) echo "ERROR: invalid lease"; exit 1;; esac
  [ -d "$RUN" ] || exit 1
  SLOT="${3:-00}"
  valid_slot "$SLOT" || exit 1
  if [ "${4:-}" != supervised ]; then write_run_identity; compact_journal; fi ;;
*) echo "ERROR: unknown action"; exit 1 ;;
esac
A="" X="" H="" P="" R1="" R2="" L="" B=""
FAIL="OFF"
ACTION="$1"
START_UPTIME=$(awk '{print int($1)}' /proc/uptime)
SUPERVISED=0
[ "${4:-}" != supervised ] || SUPERVISED=1
remove_route() {
  DEST="$1"; shift
  CURRENT=$(ip -4 route show exact "$DEST") || return 1
  [ -n "$CURRENT" ] || return 0
  case " $CURRENT " in *" $* "*) ip route del "$DEST" "$@" ;; *) return 1 ;; esac
}
# Optional work must not compete with playback on memory-constrained TVs.
# MemAvailable (not MemFree) is a kernel estimate. Missing/invalid data
# disables the optional task, not the existing VPN connection.
optional_memory_ok() {
  awk -v min="$1" '$1=="MemAvailable:" && $2 ~ /^[0-9]+$/ && $3=="kB" {n++; if($2>=min) ok=1} END{exit !(n==1 && ok==1)}' /proc/meminfo
}
stop_standby() {
  if [ -n "$B" ]; then kill "$B" 2>/dev/null || true; wait "$B" 2>/dev/null || true; B=""; fi
}
# Verify at most two alternatives, one temporary Xray at a time.
# The standby listener never changes routes or the active SOCKS endpoint.
standby_probe() (
  SP=""
  standby_finish() {
    trap - EXIT INT TERM HUP
    if [ -n "$SP" ]; then kill "$SP" 2>/dev/null || true; wait "$SP" 2>/dev/null || true; fi
    rm -f "$RUN/standby.json"
  }
  trap standby_finish EXIT
  trap 'exit 1' INT TERM HUP
  # Refuse to start when the dedicated port is already in use.
  if awk 'FNR>1 && $2 ~ /:4969$/ && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then exit 1; fi
  NPROBE=0
  for SC in "$RUN"/candidate-*.json; do
    [ ! -f "$RUN/stop" ] && [ ! -f "$RUN/next" ] || exit 0
    [ -s "$SC" ] || continue
    read -r SC_COUNTRY SC_ID < "${SC%.json}.meta" || continue
    [ "$SC_ID" != "$ID" ] || continue
    printf '%s\n' "$SC_ID" | grep -Eq '^[0-9a-f]{64}$' || continue
    [ "$SLOT" = AA ] || [ "$SLOT" = ZZ ] || [ "$SC_COUNTRY" = "$SLOT" ] || continue
    if [ -f "$RUN/avoid" ] && grep -Fxq "$SC_ID" "$RUN/avoid"; then continue; fi
    NPROBE=$((NPROBE+1))
    [ "$NPROBE" -le 2 ] || break
    optional_memory_ok 163840 || exit 0
    "$BASE/catalog-tool" standby-config "$SC" "$RUN/standby.json" || continue
    ./xray run -test -c "$RUN/standby.json" >/dev/null 2>&1 || continue
    ./xray run -c "$RUN/standby.json" >/dev/null 2>&1 &
    SP=$!
    if proxy_ready "$SP" 4969; then
      SD=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18793 --max-time 5 --max-filesize 65536 "$TRACE") || SD=""
      SIP=$(printf '%s\n' "$SD" | trace_ip)
      SLOC=$(printf '%s\n' "$SD" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
      if [ -n "$SIP" ] && [ "$SIP" != "$ENTRY" ] && [ "$SLOC" = "$SC_COUNTRY" ]; then
        ST=$(awk '{print int($1)}' /proc/uptime)
        case "$ST" in ''|*[!0-9]*) ;; *) printf '%s\n' "$ST" > "$RUN/standby-$SC_ID.ok";; esac
      fi
    fi
    kill "$SP" 2>/dev/null || true
    wait "$SP" 2>/dev/null || true
    SP=""
  done
  exit 0
)
standby_fresh() {
  [ -f "$RUN/standby-$1.ok" ] || return 1
  read -r ST < "$RUN/standby-$1.ok" || return 1
  SN=$(awk '{print int($1)}' /proc/uptime)
  case "$ST:$SN" in *[!0-9:]*|:*|*:) return 1;; esac
  [ "$SN" -ge "$ST" ] && [ "$((SN-ST))" -lt 300 ]
}
cleanup() {
  trap - EXIT INT TERM HUP
  stop_standby
  rm -f "$RUN"/standby-*.ok "$RUN/standby.json"
  if [ -n "$L" ]; then kill "$L" 2>/dev/null || true; wait "$L" 2>/dev/null || true; L=""; fi
  rm -f "$RUN/live-request" "$RUN/live-state" "$RUN/live-links" "$RUN/live-catalog" "$RUN/sub-request" "$RUN/sub-state" "$RUN/sub-body" "$RUN/sub-new" "$RUN/sub-http"
  if [ "$ACTION" != scan-worker ]; then say RESTORING; fi
  [ -z "$R1" ] || remove_route 0.0.0.0/1 dev "$TUN" || FAIL="ERROR: route cleanup failed"
  [ -z "$R2" ] || remove_route 128.0.0.0/1 dev "$TUN" || FAIL="ERROR: route cleanup failed"
  for PID in "$H" "$X" "$A"; do
    [ -z "$PID" ] || kill "$PID" 2>/dev/null || true
  done
  for PID in "$H" "$X" "$A"; do
    [ -z "$PID" ] || wait "$PID" 2>/dev/null || true
  done
  [ -z "$P" ] || remove_route "$PEER/32" via "$GW" dev "$IFACE" || FAIL="ERROR: peer route cleanup failed"
  rm -f "$RUN"/candidate-*.json "$RUN"/candidate-*.meta "$RUN/scan-plan" "$RUN/scan-history.tmp"
  if [ "$SUPERVISED" = 1 ]; then
    printf '%s\n' "$FAIL" > "$RUN/session-result"
  else
    printf '%s\n' "$FAIL" > "$BASE/last-state"
    rm -f "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log" "$RUN/owner" "$RUN/owner.tmp" "$RUN/pid" "$RUN/entry-avoid" "$RUN/entry-last.tmp"
    rmdir "$RUN" || true
  fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
die() { FAIL="ERROR: $*"; exit 1; }
retry() {
  if [ "$SUPERVISED" = 1 ]; then FAIL="RETRY: $*"; else FAIL="ERROR: $*"; fi
  exit 1
}
avoid_candidate() {
  [ "$SUPERVISED" = 1 ] || return 0
  if printf '%s\n' "${ID:-}" | grep -Eq '^[0-9a-f]{64}$'; then printf '%s\n' "$ID" >> "$RUN/avoid"; printf '%s\n' "$ID" > "$RUN/last-failed"; fi
}
check_stop() { [ ! -f "$RUN/stop" ] || exit 0; }
# Readiness instead of fixed startup sleeps; bounded, stop-aware, no external probe.
# The port was checked before launch; only the subsequently started PID may pass.
proxy_ready() {
  PR_PID="$1"; PR_PORT="$2"; PR_N=0
  while [ "$PR_N" -lt 3 ]; do
    check_stop
    kill -0 "$PR_PID" 2>/dev/null || return 1
    if awk -v port="$PR_PORT" 'FNR>1 && $2=="0100007F:" port && $4=="0A"{ok=1} END{exit !ok}' /proc/net/tcp 2>/dev/null; then return 0; fi
    [ "$PR_N" -lt 2 ] || break
    sleep 1
    PR_N=$((PR_N+1))
  done
  # Old webOS may not expose proc socket information. The actual HTTPS
  # proof is still required, so keep the previous two-second wait fallback.
  kill -0 "$PR_PID" 2>/dev/null
}
tun_ready() {
  TR_N=0
  while [ "$TR_N" -lt 4 ]; do
    check_stop
    kill -0 "$H" 2>/dev/null || return 1
    if ip -4 addr show dev "$TUN" 2>/dev/null | grep -Eq 'inet 198\.18\.0\.1(/| )'; then
      if ip link show "$TUN" 2>/dev/null | grep -Eq '<([^>]*,)?UP(,|>)'; then return 0; fi
    fi
    [ "$TR_N" -lt 3 ] || break
    sleep 1
    TR_N=$((TR_N+1))
  done
  return 1
}
# HEV terminates local TCP and relays it over SOCKS; outer MASQUE overhead
# does not imply the same MTU for this virtual interface. Keep 1500 unless
# the LAN MTU is explicitly smaller; do not touch the physical interface.
# Adaptive memory profile uses documented HEV options; no session eviction.
hev_profile() {
  HEV_MTU=1500; HEV_PROFILE=balanced
  if [ -r "/sys/class/net/$IFACE/mtu" ]; then
    read -r PHY_MTU < "/sys/class/net/$IFACE/mtu" || PHY_MTU=""
    case "$PHY_MTU" in ''|*[!0-9]*) ;; *) if [ "$PHY_MTU" -ge 1280 ] && [ "$PHY_MTU" -lt 1500 ]; then HEV_MTU="$PHY_MTU"; fi;; esac
  fi
  if ! optional_memory_ok 262144; then HEV_PROFILE=compact; fi
}
write_hev() {
  cat > "$BASE/hev.yml" <<YAML
tunnel:
  name: novatvtest
  mtu: $HEV_MTU
  ipv4: 198.18.0.1
socks5:
  address: 127.0.0.1
  port: 18792
  udp: 'udp'
YAML
  if [ "$HEV_PROFILE" = compact ]; then
    cat >> "$BASE/hev.yml" <<'YAML'
misc:
  task-stack-size: 65536
  tcp-buffer-size: 32768
  udp-recv-buffer-size: 262144
YAML
  fi
}
# Sequential, bounded fallback. Only two fixed upstream WARP peers.
# Never touch a route owned by another process, and stop if cleanup fails.
open_entry() {
  TRY=0
  PRIMARY="$PEER"; FIRST="$PRIMARY"; SECOND="$ALT_PEER"; PREFERRED_PORT=500
  if [ -s "$BASE/entry-last" ] && [ ! -f "$RUN/entry-avoid" ]; then
    SAVED_PEER=""; SAVED_PORT=""; EXTRA=""
    read -r SAVED_PEER SAVED_PORT EXTRA < "$BASE/entry-last" || SAVED_PEER=""
    if [ -z "$EXTRA" ]; then
      case "$SAVED_PORT" in 500|443|1701)
        case "$SAVED_PEER" in
          "$PRIMARY") PREFERRED_PORT="$SAVED_PORT";;
          "$ALT_PEER") FIRST="$ALT_PEER"; SECOND="$PRIMARY"; PREFERRED_PORT="$SAVED_PORT";;
        esac;;
      esac
    fi
  fi
  for GATEWAY in "$FIRST" "$SECOND"; do
    check_stop
    PEER="$GATEWAY"
    EXISTING=$(ip -4 route show exact "$PEER/32") || die "peer route inspection failed"
    [ -z "$EXISTING" ] || die "peer route already exists"
    ip route add "$PEER/32" via "$GW" dev "$IFACE" || die "peer route failed"
    P=1
    PORTS="500 443 1701"
    if [ "$GATEWAY" = "$FIRST" ]; then
      case "$PREFERRED_PORT" in 443) PORTS="443 500 1701";; 1701) PORTS="1701 500 443";; esac
    fi
    for PORT in $PORTS; do
      check_stop
      TRY=$((TRY+1))
      say "ENTRY_CHECK $TRY 6"
      journal "ENTRY_TRY peer=$PEER port=$PORT"
      ./aether --masque --peer "$PEER:$PORT" --tls-verify --bind 127.0.0.1:1819 --masque-config "$BASE/aether-masque.toml" >> aether.log 2>&1 &
      A=$!
      ATTEMPT=0
      while [ "$ATTEMPT" -lt 3 ]; do
        check_stop
        kill -0 "$A" 2>/dev/null || break
        ENTRY_DATA=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:1819 --connect-timeout 3 --max-time 4 --max-filesize 65536 "$TRACE") || ENTRY_DATA=""
        check_stop
        if printf '%s\n' "$ENTRY_DATA" | grep -q '^warp=on$'; then
          ENTRY=$(printf '%s\n' "$ENTRY_DATA" | trace_ip)
          if [ -n "$ENTRY" ]; then journal "ENTRY_OK peer=$PEER port=$PORT"; return 0; fi
        fi
        ATTEMPT=$((ATTEMPT+1))
        [ "$ATTEMPT" -ge 3 ] || sleep 2
      done
      kill "$A" 2>/dev/null || true
      wait "$A" 2>/dev/null || true
      A=""
      journal "ENTRY_UNVERIFIED peer=$PEER port=$PORT"
    done
    remove_route "$PEER/32" via "$GW" dev "$IFACE" || die "peer route cleanup failed"
    EXISTING=$(ip -4 route show exact "$PEER/32") || die "peer cleanup inspection failed"
    [ -z "$EXISTING" ] || die "peer route cleanup failed"
    P=""
  done
  return 1
}
# Run-lock owner is the only scan writer; compact only when necessary.
cap_scan_logs() {
  for F in health-v2.tsv scan-quick.tsv scan-speed.tsv quality-v1.tsv; do
    [ -f "$BASE/$F" ] || continue
    NBYTES=$(stat -c %s "$BASE/$F" 2>/dev/null) || continue
    case "$NBYTES" in ''|*[!0-9]*) continue;; esac
    if [ "$NBYTES" -gt 4194304 ]; then
      tail -n 25000 "$BASE/$F" > "$RUN/scan-history.tmp" && mv "$RUN/scan-history.tmp" "$BASE/$F" || die "cannot compact scan history"
    fi
  done
}
cap_logs() {
  for F in aether.log xray.log hev.log; do
    [ -f "$BASE/$F" ] || continue
    NBYTES=$(stat -c %s "$BASE/$F" 2>/dev/null) || continue
    case "$NBYTES" in ""|*[!0-9]*) continue;; esac
    if [ "$NBYTES" -gt 262144 ]; then : > "$BASE/$F"; fi
  done
}
cd "$BASE" || die "controller directory unavailable"
for f in xray aether hev; do [ -x "$BASE/$f" ] || die "$f missing"; done
[ -s "$BASE/aether-masque.toml" ] || die "MASQUE identity missing"
case "$(uname -m)" in aarch64|armv7l|armv7) ;; *) die "unsupported architecture";; esac
[ -c /dev/net/tun ] || die "TUN missing"
[ -x /usr/bin/nohup ] || die "nohup missing"
if ip link show "$TUN" >/dev/null 2>&1; then die "test TUN already exists"; fi
# Resolve current physical route before touching network state.
NET=$(network_path) || retry "LAN or Wi-Fi IPv4 route unavailable"
GW=${NET%% *}
IFACE=${NET#* }
case "$(local_link_state "$NET")" in DOWN|NO_ROUTE) retry "local network unavailable";; esac
for GATEWAY in "$PEER" "$ALT_PEER"; do
  EXISTING=$(ip -4 route show exact "$GATEWAY/32") || die "peer route inspection failed"
  [ -z "$EXISTING" ] || die "peer route already exists"
done
[ -z "$(ip -4 route show exact 0.0.0.0/1)" ] || die "existing split route"
[ -z "$(ip -4 route show exact 128.0.0.0/1)" ] || die "existing split route"
# Explicitly check local proxy ports before any route change.
if awk 'FNR>1 && ($2 ~ /:071B$/ || $2 ~ /:4968$/) && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then die "proxy port occupied"; fi
# Manual health scans use the same WARP -> exit chain as normal connections.
# No TUN, default-route changes or simultaneous Xray instances.
# Mixed scan: one core for a healthy server, retry only ambiguous results.
if [ "$1" = scan-worker ]; then
  [ -x "$BASE/catalog-tool" ] || die "catalog helper missing"
  SCAN_LIST="$PUBLIC"; [ "$SLOT" != ZZ ] || SCAN_LIST="$BASE/personal.json"
  [ "$SCAN_MODE" != discovery ] || SCAN_LIST="$BASE/discovery.json"
  TOTAL=$("$BASE/catalog-tool" scan-plan "$SCAN_LIST" "$SLOT" "$BASE/health-v2.tsv" "$RUN/scan-plan") || die "no servers to scan"
  case "$TOTAL" in ''|*[!0-9]*) die "invalid scan count";; esac
  [ "$TOTAL" -ge 1 ] && [ "$TOTAL" -le 20000 ] || die "invalid scan count"
  DONE=0
  say "SCANNING $SLOT $DONE $TOTAL"
  : > aether.log
  TRACE=https://www.cloudflare.com/cdn-cgi/trace
  GOOGLE=https://connectivitycheck.gstatic.com/generate_204
  MOZILLA=https://detectportal.firefox.com/success.txt
  MICROSOFT=https://www.msftconnecttest.com/connecttest.txt
  # Each request uses the explicit SOCKS chain and normal certificate validation.
  # No redirect, no cached page, bounded response size and timeout.
  fetch_probe() {
    curl -q -4fsS --noproxy "" --socks5-hostname "127.0.0.1:$1" --proto '=https' --connect-timeout 4 --max-time 5 --max-filesize 65536 -H 'Cache-Control: no-cache' -w '\n%{http_code} %{time_total}\n' "$2"
  }
  read_probe() {
    META=$(printf '%s\n' "$1" | tail -n 1)
    CODE=$(printf '%s\n' "$META" | awk '{print $1}')
    LATENCY=$(printf '%s\n' "$META" | awk '$2 ~ /^[0-9]+\.[0-9]+$/ {n=int($2*1000+0.5);if(n<1)n=1;if(n<=30000)print n}')
    [ -n "$LATENCY" ]
  }
  trace_fields() {
    PROBE_IP=$(printf '%s\n' "$1" | trace_ip)
    PROBE_LOC=$(printf '%s\n' "$1" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
    [ -n "$PROBE_IP" ] && [ -n "$PROBE_LOC" ]
  }
  entry_probe() {
    kill -0 "$A" 2>/dev/null || return 1
    E=$(fetch_probe 1819 "$TRACE") || return 1
    read_probe "$E" && [ "$CODE" = 200 ] && trace_fields "$E" || return 1
    printf '%s\n' "$E" | grep -q '^warp=on$' || return 1
    ENTRY="$PROBE_IP"
  }
  google_probe() {
    G=$(fetch_probe "$1" "$GOOGLE") || return 1
    read_probe "$G" && [ "$CODE" = 204 ]
  }
  mozilla_probe() {
    M=$(fetch_probe "$1" "$MOZILLA") || return 1
    read_probe "$M" && [ "$CODE" = 200 ] && [ "$(printf '%s\n' "$M" | sed '$d' | tr -d '\r\n')" = success ]
  }
  microsoft_probe() {
    M=$(fetch_probe "$1" "$MICROSOFT") || return 1
    read_probe "$M" && [ "$CODE" = 200 ] && [ "$(printf '%s\n' "$M" | sed '$d' | tr -d '\r\n')" = 'Microsoft Connect Test' ]
  }
  # Two distinct HTTPS providers must succeed. Microsoft can replace one
  # failing primary provider, but never counts twice. Logical checks: 2.
  web_probes() {
    WEB_COUNT=0; WEB_TIMES=""
    check_stop
    if google_probe "$1"; then WEB_COUNT=$((WEB_COUNT+1)); WEB_TIMES="$WEB_TIMES $LATENCY"; fi
    check_stop
    if mozilla_probe "$1"; then WEB_COUNT=$((WEB_COUNT+1)); WEB_TIMES="$WEB_TIMES $LATENCY"; fi
    if [ "$WEB_COUNT" -lt 2 ]; then
      check_stop
      if microsoft_probe "$1"; then WEB_COUNT=$((WEB_COUNT+1)); WEB_TIMES="$WEB_TIMES $LATENCY"; fi
    fi
    return 0
  }
  # Negative results require a working WARP reference and two web providers.
  reference_all() {
    check_stop
    entry_probe || return 1
    web_probes 1819
    [ "$WEB_COUNT" -eq 2 ]
  }
  # With no TUN and an ordinary default route, explicit peer routes are not
  # required. Use only the same allowlisted gateway/port combinations as VPN.
  scan_open_entry() {
    FIRST="$PEER"; SECOND="$ALT_PEER"; PREFERRED=500
    SAVED_PEER=""; SAVED_PORT=""; EXTRA=""
    if [ -s "$BASE/entry-last" ]; then
      read -r SAVED_PEER SAVED_PORT EXTRA < "$BASE/entry-last" || SAVED_PEER=""
      if [ -z "$EXTRA" ]; then
        case "$SAVED_PORT" in 500|443|1701)
          case "$SAVED_PEER" in "$PEER") PREFERRED="$SAVED_PORT";; "$ALT_PEER") FIRST="$ALT_PEER"; SECOND="$PEER"; PREFERRED="$SAVED_PORT";; esac;;
        esac
      fi
    fi
    for GATEWAY in "$FIRST" "$SECOND"; do
      PORTS="500 443 1701"
      if [ "$GATEWAY" = "$FIRST" ]; then case "$PREFERRED" in 443) PORTS="443 500 1701";; 1701) PORTS="1701 500 443";; esac; fi
      for PORT in $PORTS; do
        check_stop
        ./aether --masque --peer "$GATEWAY:$PORT" --tls-verify --bind 127.0.0.1:1819 --masque-config "$BASE/aether-masque.toml" >> aether.log 2>&1 &
        A=$!
        ATTEMPT=0
          while [ "$ATTEMPT" -lt 3 ]; do
          check_stop
          kill -0 "$A" 2>/dev/null || break
          if entry_probe; then journal "SCAN_ENTRY_OK peer=$GATEWAY port=$PORT"; return 0; fi
          ATTEMPT=$((ATTEMPT+1))
          [ "$ATTEMPT" -ge 3 ] || sleep 2
        done
        kill "$A" 2>/dev/null || true
        wait "$A" 2>/dev/null || true
        A=""
      done
    done
    return 1
  }
  scan_open_entry || die "WARP entry unavailable; no servers marked failed"
  add_hit() {
    HITS=$((HITS+1))
    TIMES="$TIMES $LATENCY"
  }
  # Time-limited sequential download; accept intentional timeout only after
  # enough payload and a measurable body interval. Never count an HTTP error.
  measure_scan_speed() {
    RC=0
    DATA=$(curl -q -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --proto '=https' --connect-timeout 3 --max-time 4 --max-filesize 10000000 -H 'Cache-Control: no-cache' -o /dev/null -w '%{http_code} %{size_download} %{time_starttransfer} %{time_total}\n' 'https://speed.cloudflare.com/__down?bytes=10000000' 2>/dev/null) || RC=$?
    RATE=$(printf '%s\n' "$DATA" | awk -v rc="$RC" '
      NF==4 && $1==200 && $2~/^[0-9]+$/ && $2>=131072 && $2<=10000000 &&
      $3~/^[0-9]+([.][0-9]+)?$/ && $4~/^[0-9]+([.][0-9]+)?$/ &&
      $3>0 && $4<4.5 && $4-$3>=0.15 &&
      ((rc==0 && $2==10000000) || (rc==28 && $4>=3.8 && $4-$3>=1)) {
        r=int($2*8/($4-$3)/100000+0.5);if(r>0&&r<=100000)print r
      }')
    [ -n "$RATE" ]
  }
  # Country-aware, bounded public speed tests (LibreSpeed and public looking-glass).
  # https://librespeed.org/backend-servers/servers.php
  # https://lg-ua-kyiv.friendhosting.net/ (50M public test file)
  region_target() {
    REG_URL=""; REG_KIND=""
    case "$1" in
      UA) REG_URL=https://lg-ua-kyiv.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      NL) REG_URL=https://ams.speedtest.clouvider.net/backend/garbage.php; REG_KIND=libre;;
      DE) REG_URL=https://fra.speedtest.clouvider.net/backend/garbage.php; REG_KIND=libre;;
      US) REG_URL=https://nyc.speedtest.clouvider.net/backend/garbage.php; REG_KIND=libre;;
      GB) REG_URL=https://lon.speedtest.clouvider.net/backend/garbage.php; REG_KIND=libre;;
      FI) REG_URL=https://www.librespeed.fi/backend/garbage.php; REG_KIND=libre;;
      PL) REG_URL=https://speedtest.kamilszczepanski.com/garbage.php; REG_KIND=libre;;
      CZ) REG_URL=https://speedtest.cesnet.cz/backend/garbage.php; REG_KIND=libre;;
      IT) REG_URL=https://st-be-rm2.infra.garr.it/garbage.php; REG_KIND=libre;;
      JP) REG_URL=https://librespeed.a573.net/backend/garbage.php; REG_KIND=libre;;
      RS) REG_URL=https://speedtest1.sox.rs/librespeed/backend/garbage.php; REG_KIND=libre;;
      GR) REG_URL=https://argalasti.skoultsos.eu/backend/garbage.php; REG_KIND=libre;;
      BG) REG_URL=https://lg-bg.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      CH) REG_URL=https://lg-ch.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      LV) REG_URL=https://lg-lv.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      RO) REG_URL=https://lg-ro.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      BR) REG_URL=https://lg-br.friendhosting.net/files/50MB.bin; REG_KIND=range;;
      ES) REG_URL=https://lg-es.friendhosting.net/files/50MB.bin; REG_KIND=range;;
    esac
    [ -n "$REG_URL" ]
  }
  measure_region_speed() {
    region_target "$WANT" || return 1
    RC=0
    if [ "$REG_KIND" = libre ]; then
      REG_URL="$REG_URL?ckSize=4"
      EXPECT_CODE=200
      DATA=$(curl -q -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --proto '=https' --connect-timeout 3 --max-time 4 --max-filesize 4194304 -H 'Cache-Control: no-cache' -o /dev/null -w '%{http_code} %{size_download} %{time_starttransfer} %{time_total}\n' "$REG_URL" 2>/dev/null) || RC=$?
    else
      EXPECT_CODE=206
      DATA=$(curl -q -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --proto '=https' --range 0-4194303 --connect-timeout 3 --max-time 4 --max-filesize 4194304 -H 'Cache-Control: no-cache' -o /dev/null -w '%{http_code} %{size_download} %{time_starttransfer} %{time_total}\n' "$REG_URL" 2>/dev/null) || RC=$?
    fi
    # Reject HTML errors, ignored Range, tiny or incomplete samples and non-HTTPS redirects.
    MEASURED=$(printf '%s\n' "$DATA" | awk -v rc="$RC" -v code="$EXPECT_CODE" '
      NF==4 && $1==code && $2~/^[0-9]+$/ && $2>=131072 && $2<=4194304 &&
      $3~/^[0-9]+([.][0-9]+)?$/ && $4~/^[0-9]+([.][0-9]+)?$/ &&
      $3>0 && $4<=4.5 && $4-$3>=0.15 &&
      ((rc==0 && $2==4194304) || (rc==28 && $4>=3.8 && $4-$3>=1)) {
        r=int($2*8/($4-$3)/100000+0.5);if(r>0&&r<=100000)print r,int($3*1000+0.5)
      }')
    [ -n "$MEASURED" ] || return 1
    read -r RATE REGION_MS <<EOF
$MEASURED
EOF
    [ "$RATE" -gt 0 ] && [ "$REGION_MS" -gt 0 ] || return 1
    RATE_SCOPE=REGIONAL
  }
  # Optional independent source. Only compare matching observed IPs; missing
  # or rate-limited API results are unknown, not proof of failure.
  second_geo() {
    SECOND_LOC=--
    G2=$(fetch_probe 18792 https://ipinfo.io/json) || return 1
    read_probe "$G2" && [ "$CODE" = 200 ] || return 1
    G2PARSED=$(printf '%s\n' "$G2" | sed '$d' | geo_json) || return 1
    G2IP=${G2PARSED% *}; G2LOC=${G2PARSED#* }
    [ "$G2IP" = "$1" ] && [ -n "$G2LOC" ] || return 1
    SECOND_LOC="$G2LOC"
    [ "$SECOND_LOC" = "$ACTUAL_LOC" ] || GEO_CONFLICT=1
    return 0
  }
  # The same core serves the availability and sequential download tests.
  probe_round() {
    ROUND_GEO=0; ROUND_WEB=0
    check_stop
    ./xray run -test -c "$C" > xray.log 2>&1 || { CONFIG_ERROR=1; return 1; }
    ./xray run -c "$C" >> xray.log 2>&1 &
    X=$!
    if proxy_ready "$X" 4968; then
      check_stop
      TRIES=$((TRIES+1))
      D=$(fetch_probe 18792 "$TRACE") || D=""
      if read_probe "$D" && [ "$CODE" = 200 ] && trace_fields "$D"; then
        add_hit
        GEO_SEEN=1
        ACTUAL_LOC="$PROBE_LOC"
        ROUND_IP="$PROBE_IP"
        if [ "$PROBE_IP" = "$ENTRY" ]; then SAME_IP=1
        elif [ "$PROBE_LOC" != "$WANT" ]; then GEO_MISMATCH=1
        else ROUND_GEO=1; fi
        check_stop
        if [ "$ROUND_GEO" != 1 ]; then second_geo "$ROUND_IP" || true; fi
      fi
      TRIES=$((TRIES+2))
      web_probes 18792
      HITS=$((HITS+WEB_COUNT)); TIMES="$TIMES $WEB_TIMES"
      if [ "$WEB_COUNT" -eq 2 ]; then ROUND_WEB=1; fi
      if ! kill -0 "$X" 2>/dev/null; then LOCAL_ERROR=1; fi
    else
      LOCAL_ERROR=1
    fi
    kill "$X" 2>/dev/null || true
    wait "$X" 2>/dev/null || true
    X=""
    if [ "$ROUND_GEO" = 1 ] && [ "$ROUND_WEB" = 1 ]; then GOOD_ROUNDS=$((GOOD_ROUNDS+1)); fi
    return 0
  }
  classify_scan() {
    RESULT=PARTIAL
    if [ "$LOCAL_ERROR" -eq 0 ] && [ "${GEO_MISMATCH:-0}" -eq 0 ] && [ "${SAME_IP:-0}" -eq 0 ] && [ "${GEO_CONFLICT:-0}" -eq 0 ] && { { [ "$GOOD_ROUNDS" -ge 1 ] && [ "$HITS" -ge 5 ] && [ "$TRIES" -eq 6 ]; } || { [ "$GOOD_ROUNDS" -eq 1 ] && [ "$HITS" -eq 3 ] && [ "$TRIES" -eq 3 ]; }; }; then
      RESULT=OK
    elif [ "$HITS" -eq 0 ] && [ "$TRIES" -eq 6 ] && [ "$LOCAL_ERROR" -eq 0 ] && [ "$BEFORE" = 1 ] && [ "$AFTER" = 1 ]; then
      RESULT=FAIL
    fi
    MS=0
    if [ "$HITS" -gt 0 ]; then
      MS=$(printf '%s\n' $TIMES | sort -n | awk '{a[NR]=$1} END{if(NR%2)print a[(NR+1)/2];else print int((a[NR/2]+a[NR/2+1])/2+0.5)}')
    fi
  }
  # Freeze the candidate order for this user-requested run. Generate at
  # most 20 configurations at a time; each server is tested once.
  while [ "$DONE" -lt "$TOTAL" ]; do
    check_stop
    rm -f "$RUN"/candidate-*.json "$RUN"/candidate-*.meta
    PAGE=$("$BASE/catalog-tool" scan-page "$SCAN_LIST" "$SLOT" "$BASE/health-v2.tsv" "$RUN" "$DONE") || die "cannot prepare scan page"
    case "$PAGE" in ''|*[!0-9]*) die "invalid scan page";; esac
    [ "$PAGE" -ge 1 ] && [ "$PAGE" -le 20 ] && [ "$PAGE" -le "$((TOTAL-DONE))" ] || die "invalid scan page"
    EXPECT=$((DONE+PAGE))
    for C in "$RUN"/candidate-*.json; do
    check_stop
    [ -s "$C" ] || die "missing scan candidate"
    read -r WANT ID < "${C%.json}.meta" || die "invalid candidate"
    valid_slot "$WANT" && [ "$WANT" != 00 ] && [ "$WANT" != AA ] && [ "$WANT" != ZZ ] && { [ "$SLOT" = ZZ ] || [ "$WANT" = "$SLOT" ]; } || die "invalid candidate country"
    printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$' || die "invalid candidate identifier"
    BEFORE=0; AFTER=0; HITS=0; TRIES=0; GOOD_ROUNDS=0; LOCAL_ERROR=0; CONFIG_ERROR=0; GEO_MISMATCH=0; SAME_IP=0; GEO_SEEN=0; TIMES=""
    RATE=0; SPEED_TRIED=0; REGION_MS=0; RATE_SCOPE=NONE; ACTUAL_LOC=--; SECOND_LOC=--; GEO_CONFLICT=0
    entry_probe || die "WARP entry lost; scan interrupted"
    probe_round || LOCAL_ERROR=1
    check_stop
    [ "$(network_path)" = "$NET" ] || die "local network changed; scan interrupted"
    entry_probe || die "WARP entry lost; scan interrupted"
    # Healthy servers have three successful requests including country proof.
    # Retry only doubtful ones; verify all reference endpoints on either
    # side of the retry before declaring a zero-response candidate unavailable.
    if [ "$GOOD_ROUNDS" -ne 1 ] || [ "$HITS" -ne 3 ] || [ "$LOCAL_ERROR" -ne 0 ] || [ "$GEO_CONFLICT" -ne 0 ]; then
      if reference_all; then BEFORE=1; else entry_probe || die "WARP entry lost; scan interrupted"; fi
      probe_round || LOCAL_ERROR=1
      check_stop
      entry_probe || die "WARP entry lost; scan interrupted"
      if [ "$HITS" -eq 0 ] && [ "$BEFORE" = 1 ]; then
        if reference_all; then AFTER=1; else entry_probe || die "WARP entry lost; scan interrupted"; fi
      fi
    fi
    [ "$(network_path)" = "$NET" ] || die "local network changed; scan interrupted"
    classify_scan
    REASON=ENDPOINT
    if [ "$RESULT" = OK ]; then REASON=OK
    elif [ "$RESULT" = FAIL ]; then REASON=NO_RESPONSE
    elif [ "$CONFIG_ERROR" = 1 ]; then REASON=CONFIG
    elif [ "$LOCAL_ERROR" = 1 ]; then REASON=LOCAL
    elif [ "$SAME_IP" = 1 ]; then REASON=SAME_IP
    elif [ "$GEO_CONFLICT" = 1 ]; then REASON=GEO_CONFLICT
    elif [ "$GEO_MISMATCH" = 1 ]; then REASON=GEO
    elif [ "$HITS" = 0 ]; then REASON=REFERENCE
    elif [ "$GEO_SEEN" = 0 ]; then REASON=NO_GEO
    elif [ "$GOOD_ROUNDS" = 1 ]; then REASON=UNSTABLE
    else REASON=HTTPS; fi
    check_stop
    AT=$(date +%s)
    case "$AT" in ''|*[!0-9]*) die "clock unavailable";; esac
    cap_logs
    printf '%s %s %s %s %s %s %s\n' "$ID" "$RESULT" "$MS" "$AT" "$HITS" "$TRIES" "$REASON" >> "$BASE/health-v2.tsv" || die "cannot save result"
    # Availability and quality are separate. A confirmed fresh check may retain
    # a recent speed sample, but mismatch/failure invalidates that sample.
    if [ "$RESULT" = OK ]; then
      RATE_SCOPE=KEEP
    else
      RATE_SCOPE=NONE
      printf '%s %s 0\n' "$ID" "$AT" >> "$BASE/scan-speed.tsv" || die "cannot invalidate speed result"
    fi
    printf '%s %s %s %s %s 0 0\n' "$ID" "$AT" "$ACTUAL_LOC" "$SECOND_LOC" "$RATE_SCOPE" >> "$BASE/quality-v1.tsv" || die "cannot save quality result"
    cap_scan_logs
    DONE=$((DONE+1))
    say "SCANNING $SLOT $DONE $TOTAL"
    done
    [ "$DONE" -eq "$EXPECT" ] || die "scan page incomplete"
  done
  # Only manually requested scans measure the best eight.
  # Automatic startup availability checks never download speed files.
  if [ "$SCAN_MODE" != personal-auto ] && [ "$SCAN_MODE" != quick ]; then
    check_stop
    QUALITY_TOTAL=$("$BASE/catalog-tool" scan-quality-plan "$SCAN_LIST" "$SLOT" "$BASE/health-v2.tsv" "$RUN") || die "cannot prepare quality plan"
    case "$QUALITY_TOTAL" in ''|*[!0-9]*) die "invalid quality count";; esac
    [ "$QUALITY_TOTAL" -le 8 ] || die "invalid quality count"
    if [ "$QUALITY_TOTAL" -gt 0 ]; then
      rm -f "$RUN"/candidate-*.json "$RUN"/candidate-*.meta
      PAGE=$("$BASE/catalog-tool" scan-page "$SCAN_LIST" "$SLOT" "$BASE/health-v2.tsv" "$RUN" 0) || die "cannot prepare quality page"
      [ "$PAGE" = "$QUALITY_TOTAL" ] || die "quality page mismatch"
      QDONE=0
      say "QUALITYSCAN $SLOT $QDONE $QUALITY_TOTAL"
      for C in "$RUN"/candidate-*.json; do
        check_stop
        [ -s "$C" ] || die "missing quality candidate"
        read -r WANT ID < "${C%.json}.meta" || die "invalid quality candidate"
        valid_slot "$WANT" && [ "$WANT" != 00 ] && [ "$WANT" != AA ] && [ "$WANT" != ZZ ] && { [ "$SLOT" = ZZ ] || [ "$WANT" = "$SLOT" ]; } || die "invalid quality country"
        printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$' || die "invalid quality identifier"
        entry_probe || die "WARP entry lost; speed test interrupted"
        RATE=0; REGION_MS=0; RATE_SCOPE=NONE; ACTUAL_LOC=--; SECOND_LOC=--; GEO_CONFLICT=0; QIP=""; Q_SAME=0
        if ./xray run -test -c "$C" > xray.log 2>&1; then
          ./xray run -c "$C" >> xray.log 2>&1 &
          X=$!
          if proxy_ready "$X" 4968; then
            check_stop
            D=$(fetch_probe 18792 "$TRACE") || D=""
            if read_probe "$D" && [ "$CODE" = 200 ] && trace_fields "$D"; then
              ACTUAL_LOC="$PROBE_LOC"; QIP="$PROBE_IP"
              [ "$QIP" != "$ENTRY" ] || Q_SAME=1
              if [ "$QIP" != "$ENTRY" ] && [ "$ACTUAL_LOC" = "$WANT" ]; then
                second_geo "$QIP" || true
                if [ "$GEO_CONFLICT" = 0 ]; then
                  if ! measure_region_speed; then
                    RATE=0; REGION_MS=0
                    if measure_scan_speed; then RATE_SCOPE=GLOBAL; else RATE=0; fi
                  fi
                fi
              fi
            fi
          fi
          kill "$X" 2>/dev/null || true
          wait "$X" 2>/dev/null || true
          X=""
        fi
        check_stop
        [ "$(network_path)" = "$NET" ] || die "local network changed; speed test interrupted"
        entry_probe || die "WARP entry lost; speed test interrupted"
        AT=$(date +%s)
        case "$AT" in ''|*[!0-9]*) die "clock unavailable";; esac
        # A speed failure must never mark availability failed. But a verified
        # country mismatch in stage two invalidates the previously good result.
        if [ "$ACTUAL_LOC" != -- ] && { [ "$ACTUAL_LOC" != "$WANT" ] || [ "$Q_SAME" = 1 ] || [ "$GEO_CONFLICT" = 1 ]; }; then
          QREASON=GEO
          [ "$Q_SAME" = 0 ] || QREASON=SAME_IP
          [ "$GEO_CONFLICT" = 0 ] || QREASON=GEO_CONFLICT
          printf '%s PARTIAL 0 %s 0 0 %s\n' "$ID" "$AT" "$QREASON" >> "$BASE/health-v2.tsv" || die "cannot save changed country"
          RATE=0; REGION_MS=0; RATE_SCOPE=NONE
        fi
        printf '%s %s %s\n' "$ID" "$AT" "$RATE" >> "$BASE/scan-speed.tsv" || die "cannot save speed result"
        [ "$ACTUAL_LOC" != -- ] || ACTUAL_LOC="$WANT"
        printf '%s %s %s %s %s %s %s\n' "$ID" "$AT" "$ACTUAL_LOC" "$SECOND_LOC" "$RATE_SCOPE" "$RATE" "$REGION_MS" >> "$BASE/quality-v1.tsv" || die "cannot save quality result"
        cap_scan_logs
        QDONE=$((QDONE+1))
        say "QUALITYSCAN $SLOT $QDONE $QUALITY_TOTAL"
      done
      [ "$QDONE" = "$QUALITY_TOTAL" ] || die "quality page incomplete"
    fi
  fi
  exit 0
fi
# WARP-only, optional explicit pin, or a bounded ranked batch for the chosen country.
if [ "$SLOT" = 00 ]; then
  "$BASE/catalog-tool" warp-prepare "$RUN" || die "WARP config generation failed"
else
  [ "$SLOT" != AA ] || die "choose a country"
  LIST="$PUBLIC"; [ "$SLOT" != ZZ ] || LIST="$BASE/personal.json"
  if [ -f "$RUN/pin" ]; then
    read -r PIN < "$RUN/pin" || die "manual server selection unreadable"
    "$BASE/catalog-tool" prepare "$LIST" "$SLOT" "$RUN" "$BASE/preferred-$SLOT" "$PIN" || die "selected server missing or ambiguous; choose another"
  else
    "$BASE/catalog-tool" prepare-auto "$LIST" "$SLOT" "$RUN" "$BASE/preferred-$SLOT" "$BASE/health-v2.tsv" || die "no compatible servers in selected country"
  fi
fi
hev_profile
write_hev || die "cannot write HEV configuration"
journal "HEV_PROFILE $HEV_PROFILE mtu=$HEV_MTU"
check_stop
 : > aether.log
TRACE=https://www.cloudflare.com/cdn-cgi/trace
ENTRY_DATA=""
ENTRY=""
open_entry || { touch "$RUN/entry-avoid"; retry "WARP entry unverified on all tested gateways and ports"; }
# Reuse the bounded candidate set without recreating WARP.
select_exit() {
  SKIP="$1"; LIMIT="$2"; COUNT=0; FAILED_IDS=""
  FOUND="" WANT="" ID=""
  # Prefer recently verified standby candidates only during selective recovery.
  for PASS in verified other; do
  [ "$LIMIT" != 6 ] || [ "$PASS" = other ] || continue
  for C in "$RUN"/candidate-*.json; do
    check_stop
    [ -s "$C" ] || continue
    if [ "$LIMIT" = 6 ]; then say "SELECTING $SLOT"; fi
    if [ "$SLOT" != 00 ]; then
      read -r WANT ID < "${C%.json}.meta" || continue
      valid_slot "$WANT" || continue
      printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$' || continue
      [ "$SLOT" = AA ] || [ "$SLOT" = ZZ ] || [ "$WANT" = "$SLOT" ] || continue
      if [ "$LIMIT" != 6 ]; then
        if standby_fresh "$ID"; then [ "$PASS" = verified ] || continue; else [ "$PASS" = other ] || continue; fi
      fi
      if [ -n "$SKIP" ]; then
        [ "$ID" != "$SKIP" ] || continue
        if [ -f "$RUN/avoid" ] && grep -Fxq "$ID" "$RUN/avoid"; then continue; fi
      fi
    fi
    [ "$SLOT" != 00 ] || [ "$PASS" = other ] || continue
    COUNT=$((COUNT+1))
    [ "$COUNT" -le "$LIMIT" ] || return 1
    ./xray run -test -c "$C" > xray.log 2>&1 || { journal "EXIT_CONFIG_REJECTED"; continue; }
    ./xray run -c "$C" >> xray.log 2>&1 &
    X=$!
    if proxy_ready "$X" 4968; then
      check_stop
      EXIT_DATA=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --connect-timeout 5 --max-time 10 --max-filesize 65536 "$TRACE") || EXIT_DATA=""
      EXIT_IP=$(printf '%s\n' "$EXIT_DATA" | trace_ip)
      EXIT_LOC=$(printf '%s\n' "$EXIT_DATA" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
      if [ -n "$EXIT_IP" ]; then
        if [ "$SLOT" = 00 ]; then
          if printf '%s\n' "$EXIT_DATA" | grep -q '^warp=on$'; then FOUND=1; return 0; fi
        elif [ "$EXIT_IP" != "$ENTRY" ] && [ "$EXIT_LOC" = "$WANT" ]; then
          # Only deprioritize unsuccessful candidates when another exit proves the shared path.
          if [ "$SUPERVISED" = 1 ]; then for FID in $FAILED_IDS; do printf '%s\n' "$FID" >> "$RUN/avoid"; done; fi
          FOUND=1; return 0
        fi
      fi
    fi
    kill "$X" 2>/dev/null || true
    wait "$X" 2>/dev/null || true
    X=""
    if printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$'; then FAILED_IDS="$FAILED_IDS $ID"; fi
  done
  done
  journal "EXIT_BATCH_UNVERIFIED count=$COUNT"
  return 1
}
select_exit "" 6 || {
  WITNESS=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 5 --max-filesize 65536 "$TRACE") || WITNESS=""
  if ! printf '%s\n' "$WITNESS" | grep -q '^warp=on$'; then
    touch "$RUN/entry-avoid"
    journal "EXIT_BATCH_SHARED_ENTRY_UNVERIFIED"
    retry "WARP entry lost during exit selection"
  fi
  if [ -f "$RUN/pin" ]; then retry "selected server unavailable"; elif [ "$SLOT" = 00 ]; then retry "WARP exit unavailable"; else retry "country exits unavailable"; fi
}
check_stop
: > hev.log
./hev hev.yml >> hev.log 2>&1 &
H=$!
if ! tun_ready; then
  # Fall back to the original config only before installing any split routes.
  kill "$H" 2>/dev/null || true
  wait "$H" 2>/dev/null || true
  H=""
  if ip link show "$TUN" >/dev/null 2>&1; then die "TUN remains after HEV startup failure"; fi
  if [ "$HEV_PROFILE" != balanced ] || [ "$HEV_MTU" != 1500 ]; then
    check_stop
    HEV_PROFILE=balanced; HEV_MTU=1500
    write_hev || die "cannot write fallback HEV configuration"
    journal "HEV_PROFILE_FALLBACK"
    ./hev hev.yml >> hev.log 2>&1 &
    H=$!
    tun_ready || retry "Hev startup failed"
  else
    retry "Hev startup failed"
  fi
fi
check_stop
kill -0 "$H" || retry "Hev stopped"
ip link show "$TUN" >/dev/null || die "TUN missing"
ip route add 0.0.0.0/1 dev "$TUN" || die "first route failed"
R1=1
ip route add 128.0.0.0/1 dev "$TUN" || die "second route failed"
R2=1
[ "$(network_path)" = "$NET" ] || retry "local network changed"
ip route get 1.1.1.1 | grep -q "dev $TUN" || die "route proof failed"
# HTTPS proof checks IPv4 routing and reports only validated public metadata.
prove() {
  PROOF_UNAVAILABLE=1; PROOF_REASON=primary_unavailable
  DATA=$(curl -q -4fsS --proto '=https' --noproxy '*' --connect-timeout 5 --max-time 10 --max-filesize 65536 "$TRACE") || { PROOF_REASON="primary_curl_$?"; return 1; }
  NEW_LOC=$(printf '%s\n' "$DATA" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
  NEW_COLO=$(printf '%s\n' "$DATA" | grep -E '^colo=[A-Z]{3}$' | head -n 1 | cut -d= -f2)
  NEW_PUB=$(printf '%s\n' "$DATA" | trace_ip)
  [ -n "$NEW_PUB" ] || { PROOF_REASON=primary_invalid_ip; return 1; }
  [ "$SLOT" = 00 ] || [ -n "$NEW_LOC" ] || { PROOF_REASON=primary_missing_country; return 1; }
  PROOF_UNAVAILABLE=0; PROOF_REASON=primary_mismatch
  if [ "$SLOT" = 00 ]; then
    printf '%s\n' "$DATA" | grep -q '^warp=on$' || return 1
  else
    [ "$NEW_LOC" = "$WANT" ] && [ "$NEW_PUB" != "$ENTRY" ] || return 1
    if [ "$NEW_PUB" != "$EXIT_IP" ]; then
      # Accept rotation only if the new global exit agrees with the actual proxy.
      E=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:1819 --connect-timeout 5 --max-time 10 --max-filesize 65536 "$TRACE") || return 1
      printf '%s\n' "$E" | grep -q '^warp=on$' || return 1
      FRESH_ENTRY=$(printf '%s\n' "$E" | trace_ip)
      [ -n "$FRESH_ENTRY" ] && [ "$NEW_PUB" != "$FRESH_ENTRY" ] || return 1
      S=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --connect-timeout 5 --max-time 10 --max-filesize 65536 "$TRACE") || return 1
      S_IP=$(printf '%s\n' "$S" | trace_ip)
      S_LOC=$(printf '%s\n' "$S" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
      [ "$S_IP" = "$NEW_PUB" ] && [ "$S_LOC" = "$WANT" ] || return 1
      ENTRY="$FRESH_ENTRY"
      EXIT_IP="$NEW_PUB"
    fi
  fi
  PROOF_REASON=verified
  LOC="$NEW_LOC"; COLO="$NEW_COLO"; PUB="$NEW_PUB"
  return 0
}
# IPinfo legacy endpoint is best effort and may return 429 at shared public IPs.
# Never use it to create a fresh trust baseline or override an observed mismatch.
monitor_info() {
  MI_REASON=unknown
  MI_DATA=$(curl -q -4fsS --proto '=https' "$@" --connect-timeout 4 --max-time 6 --max-filesize 65536 https://ipinfo.io/json) || { MI_REASON="curl_$?"; return 1; }
  MI_PARSED=$(printf '%s\n' "$MI_DATA" | geo_json) || { MI_REASON=invalid_json; return 1; }
  MI_IP=${MI_PARSED% *}; MI_LOC=${MI_PARSED#* }
  [ -n "$MI_LOC" ] && [ -n "$MI_IP" ]
}
monitor_prove() {
  if prove; then
    [ "${MONITOR_SOURCE:-primary}" = primary ] || journal "HEALTH_PRIMARY_RESTORED"
    MONITOR_SOURCE=primary
    return 0
  fi
  [ "$PROOF_UNAVAILABLE" = 1 ] || return 1
  [ -n "${PUB:-}" ] && [ -n "${LOC:-}" ] || return 1
  check_stop
  monitor_info --noproxy '*' || { journal "HEALTH_GEO_FALLBACK_UNAVAILABLE path=tun reason=$MI_REASON"; return 1; }
  [ "$MI_IP" = "$PUB" ] && [ "$MI_LOC" = "$LOC" ] || { PROOF_UNAVAILABLE=0; journal "HEALTH_GEO_FALLBACK_MISMATCH path=tun"; return 1; }
  if [ "$SLOT" != 00 ]; then [ "$MI_LOC" = "$WANT" ] && [ "$MI_IP" != "$ENTRY" ] || { PROOF_UNAVAILABLE=0; return 1; }; fi
  check_stop
  monitor_info --noproxy "" --socks5-hostname 127.0.0.1:18792 || { journal "HEALTH_GEO_FALLBACK_UNAVAILABLE path=proxy reason=$MI_REASON"; return 1; }
  [ "$MI_IP" = "$PUB" ] && [ "$MI_LOC" = "$LOC" ] || { PROOF_UNAVAILABLE=0; journal "HEALTH_GEO_FALLBACK_MISMATCH path=proxy"; return 1; }
  [ "$(network_path)" = "$NET" ] || { PROOF_UNAVAILABLE=0; return 1; }
  ip route get 1.1.1.1 | grep -Eq "dev $TUN( |$)" || { PROOF_UNAVAILABLE=0; return 1; }
  ip route get "$PEER" | grep -Eq "dev $IFACE( |$)" || { PROOF_UNAVAILABLE=0; return 1; }
  [ "${MONITOR_SOURCE:-primary}" = fallback ] || journal "HEALTH_FALLBACK_SAME_EXIT"
  MONITOR_SOURCE=fallback
  return 0
}
# The previously proved tunnel may still carry normal HTTPS traffic while
# geolocation services time out. Reachability is not identity/country proof.
# A successful check MUST NOT produce ON_IPV4 or reset the miss counter.
health_web_probe() {
  check_stop
  HW=$(curl -q -4fsS --proto '=https' "$@" --connect-timeout 3 --max-time 4 --max-filesize 4096 -o /dev/null -w '%{http_code}' https://connectivitycheck.gstatic.com/generate_204) || HW=""
  [ "$HW" = 204 ] && return 0
  check_stop
  HW=$(curl -q -4fsS --proto '=https' "$@" --connect-timeout 3 --max-time 4 --max-filesize 4096 -w '\n%{http_code}' https://detectportal.firefox.com/success.txt) || return 1
  [ "$(printf '%s\n' "$HW" | tail -n 1)" = 200 ] && [ "$(printf '%s\n' "$HW" | sed '$d' | tr -d '\r\n')" = success ]
}
health_routes_match() {
  [ "$(network_path)" = "$NET" ] &&
  ip route get 1.1.1.1 | grep -Eq "dev $TUN( |$)" &&
  ip route get "$PEER" | grep -Eq "dev $IFACE( |$)"
}
health_reachable() {
  health_routes_match || return 1
  # Bind system probes to the actual tunnel; never fall back to physical NIC.
  health_web_probe --noproxy '*' --interface "$TUN" || { journal "HEALTH_WEB_UNREACHABLE path=tun"; return 1; }
  health_web_probe --noproxy "" --socks5-hostname 127.0.0.1:18792 || { journal "HEALTH_WEB_UNREACHABLE path=proxy"; return 1; }
  health_routes_match
}
# Grace is bounded from the FIRST miss, not extended by repeated probes.
health_grace() {
  [ "$PROOF_UNAVAILABLE" = 1 ] && [ "$MISMATCH_SEEN" = 0 ] || return 1
  HG_NOW=$(uptime_s)
  case "$HG_NOW:$FIRST_MISS" in *[!0-9:]*|:*|*:) return 1;; esac
  [ "$FIRST_MISS" -gt 0 ] && [ "$HG_NOW" -ge "$FIRST_MISS" ] && [ "$((HG_NOW-FIRST_MISS))" -lt 120 ] || return 1
  health_reachable || return 1
  HG_NOW=$(uptime_s)
  case "$HG_NOW" in ''|*[!0-9]*) return 1;; esac
  [ "$HG_NOW" -ge "$FIRST_MISS" ] && [ "$((HG_NOW-FIRST_MISS))" -lt 120 ]
}
uptime_s() { awk '{print int($1)}' /proc/uptime; }
# Passive receive-side evidence, not proof of egress identity or video playback.
# Count substantial incoming bytes, not outbound retries or small keepalives.
flow_reset() {
  FLOW_PREV=""; FLOW_PREV_AT=0; FLOW_LAST_ACTIVE=0; FLOW_ACTIVE=0; FLOW_DEFERRED=0; FLOW_HOLD=35; FLOW_STREAK=0; RECOVERY_PENDING=0
}
flow_read() {
  FLOW_CUR=""
  [ -r "/sys/class/net/$TUN/statistics/rx_bytes" ] || return 1
  read -r FLOW_CUR < "/sys/class/net/$TUN/statistics/rx_bytes" 2>/dev/null || return 1
  case "$FLOW_CUR" in ''|*[!0-9]*) return 1;; esac
  [ "${#FLOW_CUR}" -le 20 ]
}
flow_delta() {
  # awk avoids 32-bit shell arithmetic overflow on long ARMv7 sessions.
  awk -v old="$1" -v new="$2" -v min="$3" 'BEGIN{exit !(new+0>=old+0 && new-old>=min)}'
}
# A large burst followed by a quiet interval is consistent with buffering
# video ahead of playback. Hold that session longer, but don't treat it as
# evidence of current IP/country. Continuous data uses the usual quiet limit.
flow_credit() {
  FC_AT="$1"
  FC_GAP=0
  if [ "$FLOW_LAST_ACTIVE" -gt 0 ] && [ "$FC_AT" -ge "$FLOW_LAST_ACTIVE" ]; then FC_GAP=$((FC_AT-FLOW_LAST_ACTIVE)); fi
  if [ "$FLOW_LAST_ACTIVE" -eq 0 ] || [ "$FC_GAP" -ge 8 ]; then
    FLOW_STREAK=0
    if flow_delta "$FLOW_PREV" "$FLOW_CUR" 4194304; then
      FLOW_HOLD=100
      journal "HEALTH_BUFFER_WINDOW seconds=100"
    else
      # Don't shorten a recently observed buffer window on a small trailing packet.
      if [ "$FLOW_LAST_ACTIVE" -eq 0 ] || [ "$FC_GAP" -ge "$FLOW_HOLD" ]; then FLOW_HOLD=35; fi
    fi
  elif [ "$FC_GAP" -gt 0 ]; then
    FLOW_STREAK=$((FLOW_STREAK+1))
    # After sustained receives, prefer timely loss detection again.
    if [ "$FLOW_STREAK" -ge 6 ] && [ "$FLOW_HOLD" -gt 35 ]; then FLOW_HOLD=35; fi
  fi
  FLOW_LAST_ACTIVE="$FC_AT"
}
flow_forget() { FLOW_LAST_ACTIVE=0; FLOW_HOLD=35; FLOW_STREAK=0; }
flow_recent() {
  [ "$FLOW_LAST_ACTIVE" -gt 0 ] && [ "$1" -ge "$FLOW_LAST_ACTIVE" ] && [ "$(($1-FLOW_LAST_ACTIVE))" -lt "$FLOW_HOLD" ]
}
flow_sample() {
  FLOW_ACTIVE=0
  if ! flow_read; then FLOW_PREV=""; flow_forget; return 0; fi
  if [ -n "$FLOW_PREV" ]; then
    if [ "$NOW" -lt "$FLOW_PREV_AT" ] || ! flow_delta "$FLOW_PREV" "$FLOW_CUR" 0; then
      flow_forget
    elif [ "$((NOW-FLOW_PREV_AT))" -le 10 ] && flow_delta "$FLOW_PREV" "$FLOW_CUR" 65536; then
      flow_credit "$NOW"
    fi
  fi
  FLOW_PREV="$FLOW_CUR"; FLOW_PREV_AT="$NOW"
  if flow_recent "$NOW"; then FLOW_ACTIVE=1; fi
}
# The probe itself receives at most small bounded replies. Only a much larger
# incoming burst during a probe is evidence of other real traffic. Always
# rebase after probing, so our own downloads cannot sustain passive mode.
flow_after_probe() {
  FA_NOW=$(uptime_s)
  FLOW_ACTIVE=0
  case "$FA_NOW" in ''|*[!0-9]*) FLOW_PREV=""; flow_forget; return 0;; esac
  if ! flow_read; then FLOW_PREV=""; flow_forget; return 0; fi
  if [ -n "$FLOW_PREV" ]; then
    if [ "$FA_NOW" -lt "$FLOW_PREV_AT" ] || ! flow_delta "$FLOW_PREV" "$FLOW_CUR" 0; then
      flow_forget
    elif [ "$((FA_NOW-FLOW_PREV_AT))" -le 60 ] && flow_delta "$FLOW_PREV" "$FLOW_CUR" 1048576; then
      flow_credit "$FA_NOW"
    fi
  fi
  FLOW_PREV="$FLOW_CUR"; FLOW_PREV_AT="$FA_NOW"
  if flow_recent "$FA_NOW"; then FLOW_ACTIVE=1; fi
}
flow_should_defer() {
  [ "$FLOW_ACTIVE" = 1 ] || return 1
  # An observed wrong exit/country must still be handled even during traffic.
  [ "$MISSES" -eq 0 ] || { [ "$MISMATCH_SEEN" = 0 ] && [ "${PROOF_UNAVAILABLE:-0}" = 1 ]; }
}
flow_defer() {
  RECOVERY_PENDING=0
  if [ "$FLOW_DEFERRED" = 0 ]; then journal "HEALTH_DEFERRED_ACTIVE_TRAFFIC"; FLOW_DEFERRED=1; fi
  [ "$MISSES" -eq 0 ] || say DEGRADED_REACHABLE
}

# Even after three failed geo checks, payload may have resumed during the
# final witness calls. Check the receive counter immediately before any
# destructive recovery, then allow one short probe-free sample for small
# bursts. Never defer an affirmative identity mismatch or local failure.
flow_recheck_before_recovery() {
  [ "${PROOF_UNAVAILABLE:-0}" = 1 ] && [ "$MISMATCH_SEEN" = 0 ] || return 1
  check_stop
  kill -0 "$A" 2>/dev/null && kill -0 "$X" 2>/dev/null && kill -0 "$H" 2>/dev/null && health_routes_match || return 1
  [ "$(local_link_state "$NET")" = READY ] || return 1
  flow_after_probe
  if ! flow_should_defer; then
    sleep 2
    check_stop
    NOW=$(uptime_s)
    case "$NOW" in ''|*[!0-9]*) return 1;; esac
    flow_sample
    flow_should_defer || return 1
  fi
  check_stop
  kill -0 "$A" 2>/dev/null && kill -0 "$X" 2>/dev/null && kill -0 "$H" 2>/dev/null && health_routes_match || return 1
  [ "$(local_link_state "$NET")" = READY ] || return 1
  journal "HEALTH_LATE_TRAFFIC_PRESERVED"
  flow_defer
  NEXT=$(uptime_s)
  return 0
}
# Require a second recovery decision after a probe-free interval when the
# evidence is unavailable, rather than a positive identity/local failure.
health_wait_recovery_confirmation() {
  [ "${PROOF_UNAVAILABLE:-0}" = 1 ] && [ "$MISMATCH_SEEN" = 0 ] || return 1
  check_stop
  kill -0 "$A" 2>/dev/null && kill -0 "$X" 2>/dev/null && kill -0 "$H" 2>/dev/null && health_routes_match || return 1
  [ "$(local_link_state "$NET")" = READY ] || return 1
  HC_NOW=$(uptime_s)
  case "$HC_NOW" in ''|*[!0-9]*) return 1;; esac
  if [ "${RECOVERY_PENDING:-0}" -eq 0 ]; then
    RECOVERY_PENDING="$((HC_NOW+30))"
    journal "HEALTH_RECOVERY_CONFIRM_WAIT seconds=30"
  elif [ "$HC_NOW" -ge "$RECOVERY_PENDING" ]; then
    journal "HEALTH_RECOVERY_CONFIRMED"
    return 1
  fi
  say "DEGRADED $MISSES 3"
  NEXT="$RECOVERY_PENDING"
  return 0
}
record_exit() {
  if [ "$SLOT" != 00 ]; then
    PROOF_AT=$(date +%s)
    case "$PROOF_AT" in ''|*[!0-9]*) ;; *)
      if printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$' && { [ ! -f "$BASE/health-v2.tsv" ] || [ "$(wc -c < "$BASE/health-v2.tsv")" -lt 4194304 ]; }; then
        printf '%s OK 0 %s 0 0 TUN_OK\n' "$ID" "$PROOF_AT" >> "$BASE/health-v2.tsv" || true
      fi;;
    esac
    printf '%s\n' "$ID" > "$BASE/preferred-$SLOT"
    RFILE="$BASE/recent-$SLOT"
    { printf '%s\n' "$ID"; if [ -f "$RFILE" ]; then cat "$RFILE"; fi; } | awk 'length($0)==64&&!seen[$0]++{print;if(++n==8)exit}' > "$RUN/recent.tmp" && mv "$RUN/recent.tmp" "$RFILE" || true
  fi
}
# Child belongs to the existing session lock; no separate catalog writer.
# Explicit loopback SOCKS, no direct fallback. Aether must remain verified.
# User-requested, one-shot HTTPS import through WARP only. No redirects,
# no fallback outside VPN, no URL or credentials in the event journal.
subscription_refresh() (
  LP=""; RESULT=FAILED
  sub_finish() {
    trap - EXIT INT TERM HUP
    if [ -n "$LP" ]; then kill "$LP" 2>/dev/null || true; wait "$LP" 2>/dev/null || true; fi
    rm -f "$RUN/sub-request" "$RUN/sub-body" "$RUN/sub-new" "$RUN/sub-http"
    printf '%s\n' "$RESULT" > "$RUN/sub-state"
  }
  trap sub_finish EXIT
  trap 'RESULT=CANCELLED; exit 1' INT TERM HUP
  optional_memory_ok 196608 || exit 1
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) exit 1;; esac
  [ "$FREE" -ge 34816 ] || exit 1
  read -r URL < "$RUN/sub-request" || exit 1
  rm -f "$RUN/sub-request"
  [ ! -f "$RUN/stop" ] || { RESULT=CANCELLED; exit 1; }
  curl -q -4fsS --noproxy "" --socks5-hostname 127.0.0.1:1819 --proto '=https' --globoff --connect-timeout 8 --max-time 25 --max-filesize 524288 --url "$URL" -o "$RUN/sub-body" -w '%{http_code}' > "$RUN/sub-http" 2>/dev/null &
  LP=$!
  wait "$LP" || { LP=""; exit 1; }
  LP=""
  [ ! -f "$RUN/stop" ] || { RESULT=CANCELLED; exit 1; }
  [ "$(cat "$RUN/sub-http" 2>/dev/null)" = 200 ] || exit 1
  optional_memory_ok 196608 || exit 1
  "$BASE/catalog-tool" subscription-import "$RUN/sub-body" "$RUN/sub-new" >/dev/null 2>&1 &
  LP=$!
  wait "$LP" || { LP=""; exit 1; }
  LP=""
  [ -s "$RUN/sub-new" ] && [ ! -f "$RUN/stop" ] || { RESULT=CANCELLED; exit 1; }
  kill -0 "$A" 2>/dev/null || exit 1
  mv "$RUN/sub-new" "$BASE/personal.json" || exit 1
  RESULT=OK
  exit 0
)
live_refresh() (
  LP=""; RESULT=FAILED
  live_finish() {
    trap - EXIT INT TERM HUP
    if [ -n "$LP" ]; then kill "$LP" 2>/dev/null || true; wait "$LP" 2>/dev/null || true; fi
    rm -f "$RUN/live-links" "$RUN/live-catalog"
    printf '%s\n' "$RESULT" > "$RUN/live-state"
  }
  trap live_finish EXIT
  trap 'RESULT=CANCELLED; exit 1' INT TERM HUP
  optional_memory_ok 196608 || exit 1
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) exit 1;; esac
  [ "$FREE" -ge 34816 ] || exit 1
  RAW_K=$(((FREE-33792)/3))
  [ "$RAW_K" -le 16384 ] || RAW_K=16384
  curl -4fsSL --noproxy "" --socks5-hostname 127.0.0.1:1819 --proto '=https' --proto-redir '=https' --max-time 60 --max-filesize "$((RAW_K*1024))" 'https://raw.githubusercontent.com/justVisiting992/xray-Config-Collector/main/mixed_iran.txt' -o "$RUN/live-links" &
  LP=$!
  wait "$LP" || { LP=""; exit 1; }
  LP=""
  [ ! -f "$RUN/stop" ] || { RESULT=CANCELLED; exit 1; }
  FREE=$(df -Pk "$BASE" | awk 'END{print $4}')
  case "$FREE" in ''|*[!0-9]*) exit 1;; esac
  [ "$FREE" -gt 33792 ] || exit 1
  OUT_K=$((FREE-33792))
  [ "$OUT_K" -le 32768 ] || OUT_K=32768
  optional_memory_ok 196608 || exit 1
  "$BASE/catalog-tool" import "$RUN/live-links" "$RUN/live-catalog" "$((OUT_K*1024))" &
  LP=$!
  wait "$LP" || { LP=""; exit 1; }
  LP=""
  [ -s "$RUN/live-catalog" ] || exit 1
  [ ! -f "$RUN/stop" ] || { RESULT=CANCELLED; exit 1; }
  kill -0 "$A" 2>/dev/null || exit 1
  mv "$RUN/live-catalog" "$BASE/countries.json" || exit 1
  RESULT=OK
  exit 0
)
# Preserve WARP and HEV and the owned IPv4 routes; TCP sessions can break.
switch_exit() {
  check_stop
  [ "$SUPERVISED" = 1 ] || return 1
  kill -0 "$A" 2>/dev/null && kill -0 "$H" 2>/dev/null || return 1
  ip route get 1.1.1.1 | grep -q "dev $TUN" || return 1
  ip route get "$PEER" | grep -q "dev $IFACE" || return 1
  SWITCH_NOW=$(uptime_s)
  case "$SWITCH_NOW" in ''|*[!0-9]*) return 1;; esac
  if [ "$((SWITCH_NOW-SWITCH_WINDOW))" -ge 300 ]; then SWITCH_COUNT=0; SWITCH_WINDOW="$SWITCH_NOW"; fi
  [ "$SWITCH_COUNT" -lt 2 ] || return 1
  SWITCH_COUNT=$((SWITCH_COUNT+1))
  say "SWITCHING $SLOT"
  stop_standby
  journal "EXIT_SWITCH $SLOT"
  E=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 5 --max-filesize 65536 "$TRACE") || return 1
  printf '%s\n' "$E" | grep -q '^warp=on$' || return 1
  FRESH_ENTRY=$(printf '%s\n' "$E" | trace_ip)
  [ -n "$FRESH_ENTRY" ] || return 1
  ENTRY="$FRESH_ENTRY"
  OLD_ID=""
  if [ "$SLOT" != 00 ] && [ ! -f "$RUN/pin" ]; then OLD_ID="$ID"; avoid_candidate; fi
  if [ -n "$X" ]; then
    kill "$X" 2>/dev/null || true
    wait "$X" 2>/dev/null || true
    X=""
  fi
  check_stop
  select_exit "$OLD_ID" 3 || return 1
  check_stop
  kill -0 "$A" 2>/dev/null && kill -0 "$H" 2>/dev/null || return 1
  ip route get 1.1.1.1 | grep -q "dev $TUN" || return 1
  ip route get "$PEER" | grep -q "dev $IFACE" || return 1
  prove || return 1
  MONITOR_SOURCE=primary
  record_exit
  SWITCH_NOW=$(uptime_s)
  case "$SWITCH_NOW" in ''|*[!0-9]*) return 1;; esac
  printf '%s\n' "$SWITCH_NOW" > "$RUN/healthy-since" || return 1
  NEXT=$((SWITCH_NOW+60))
  MISSES=0; FIRST_MISS=0; MISMATCH_SEEN=0
  flow_reset
  journal "EXIT_SWITCH_OK $SLOT relay=$(printf '%.10s' "${ID:--}")"
  return 0
}
prove || { avoid_candidate; retry "global exit proof failed"; }
# Record failed selection only after another candidate proves the full TUN.
# Do not invent latency, mark the server dead, or penalize shared WARP failure.
if [ "$SLOT" != 00 ] && [ -n "$FAILED_IDS" ] && { [ ! -f "$BASE/health-v2.tsv" ] || [ "$(wc -c < "$BASE/health-v2.tsv")" -lt 4194304 ]; }; then
  FEEDBACK_AT=$(date +%s)
  case "$FEEDBACK_AT" in ''|*[!0-9]*) ;; *)
    for FID in $(printf '%s\n' $FAILED_IDS | sort -u); do
      if [ "$FID" != "$ID" ] && printf '%s\n' "$FID" | grep -Eq '^[0-9a-f]{64}$'; then
        printf '%s PARTIAL 0 %s 0 0 CONNECT\n' "$FID" "$FEEDBACK_AT" >> "$BASE/health-v2.tsv" || true
      fi
    done
    ;;
  esac
fi
record_exit
# Remember only a globally proven connection. Never store relay credentials.
if printf '%s %s\n' "$PEER" "$PORT" > "$RUN/entry-last.tmp"; then mv "$RUN/entry-last.tmp" "$BASE/entry-last" || true; fi
rm -f "$RUN/entry-avoid"
BEGIN=$(uptime_s)
case "$START_UPTIME:$BEGIN" in *[!0-9:]*|:*|*:) journal "CONNECTED $SLOT";; *) journal "CONNECTED $SLOT startup_seconds=$((BEGIN-START_UPTIME)) relay=$(printf '%.10s' "${ID:--}")";; esac
case "$BEGIN" in ''|*[!0-9]*) die "monotonic clock unavailable";; esac
if [ "$SUPERVISED" = 1 ]; then printf '%s\n' "$BEGIN" > "$RUN/healthy-since"; fi
NEXT=$((BEGIN+60))
MISSES=0; FIRST_MISS=0; MISMATCH_SEEN=0
flow_reset
SWITCH_COUNT=0; SWITCH_WINDOW="$BEGIN"
while :; do
  check_stop
  NOW=$(uptime_s)
  case "$NOW" in ''|*[!0-9]*) die "monotonic clock unavailable";; esac
  ELAPSED=$((NOW-BEGIN))
  if [ "$LEASE" = 0 ]; then
    N="U$ELAPSED"
  else
    N=$((LEASE-ELAPSED))
    [ "$N" -gt 0 ] || break
  fi
  if [ -f "$RUN/next" ] && [ "$SLOT" != 00 ] && [ ! -f "$RUN/pin" ]; then
    rm -f "$RUN/next"
    if switch_exit; then continue; fi
    avoid_candidate; retry "next requested"
  fi
  [ "$(network_path)" = "$NET" ] || retry "local network changed"
  if ! kill -0 "$A" 2>/dev/null; then touch "$RUN/entry-avoid"; retry "Aether exited"; fi
  if ! kill -0 "$X" 2>/dev/null; then
    if switch_exit; then continue; fi
    avoid_candidate; retry "Xray exited"
  fi
  if ! kill -0 "$H" 2>/dev/null; then retry "Hev exited"; fi
  case "$(local_link_state "$NET")" in DOWN|NO_ROUTE) retry "local network unavailable";; esac
  ip route get 1.1.1.1 | grep -q "dev $TUN" || die "route changed"
  ip route get "$PEER" | grep -Eq "dev $IFACE( |$)" || retry "peer route changed"
  flow_sample
  if [ "$NOW" -ge "$NEXT" ] && flow_should_defer; then
    # Keep NEXT due; on the first quiet interval active checking resumes.
    flow_defer
  elif [ "$NOW" -ge "$NEXT" ]; then
    if [ "$FLOW_DEFERRED" = 1 ]; then journal "HEALTH_RESUMED_IDLE"; FLOW_DEFERRED=0; fi
    cap_logs
    if [ "$MISSES" -eq 0 ]; then say CHECKING; fi
    if monitor_prove; then
      flow_after_probe
      check_stop
      [ "$MISSES" -eq 0 ] || journal "HEALTH_RESTORED misses=$MISSES"
      MISSES=0; FIRST_MISS=0; MISMATCH_SEEN=0; RECOVERY_PENDING=0
      PROBE_GAP=60
      NEXT=$(($(uptime_s)+PROBE_GAP))
    else
      flow_after_probe
      check_stop
      if [ "$MISSES" -eq 0 ]; then FIRST_MISS=$(uptime_s); fi
      [ "${PROOF_UNAVAILABLE:-0}" = 1 ] || MISMATCH_SEEN=1
      MISSES=$((MISSES+1))
      journal "HEALTH_MISS attempt=$MISSES primary_unavailable=${PROOF_UNAVAILABLE:-0} reason=${PROOF_REASON:-unknown}"
      if flow_should_defer; then
        flow_defer
        NEXT=$(uptime_s)
        continue
      fi
      if [ "$MISSES" -ge 3 ]; then
        if health_grace; then
          flow_after_probe
          check_stop
          journal "HEALTH_WEB_OK_GEO_UNVERIFIED elapsed=$((HG_NOW-FIRST_MISS))"
          say DEGRADED_REACHABLE
          NEXT=$((HG_NOW+15))
          continue
        fi
        flow_after_probe
        if flow_should_defer; then
          flow_defer
          NEXT=$(uptime_s)
          continue
        fi
        journal "HEALTH_RECOVERY_REQUIRED no_grace"
        WITNESS=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 5 --max-filesize 65536 "$TRACE") || WITNESS=""
        check_stop
        if ! printf '%s\n' "$WITNESS" | grep -q '^warp=on$'; then
          journal "HEALTH_WITNESS_ENTRY_UNVERIFIED"
          if ! printf '%s\n' "$WITNESS" | grep -q '^warp=off$' && { flow_recheck_before_recovery || health_wait_recovery_confirmation; }; then continue; fi
          touch "$RUN/entry-avoid"; retry "WARP entry unverified"
        fi
        journal "HEALTH_WITNESS_ENTRY_OK"
        WITNESS=$(curl -q -4fsS --proto '=https' --noproxy "" --socks5-hostname 127.0.0.1:18792 --max-time 5 --max-filesize 65536 "$TRACE") || WITNESS=""
        check_stop
        if [ "$SLOT" = 00 ]; then
          if ! printf '%s\n' "$WITNESS" | grep -q '^warp=on$'; then
            if ! printf '%s\n' "$WITNESS" | grep -q '^warp=off$' && { flow_recheck_before_recovery || health_wait_recovery_confirmation; }; then continue; fi
            retry "Xray WARP unverified"
          fi
        else
          WIP=$(printf '%s\n' "$WITNESS" | trace_ip)
          WLOC=$(printf '%s\n' "$WITNESS" | grep -E '^loc=[A-Z]{2}$' | head -n1 | cut -d= -f2)
          if [ -z "$WIP" ] || [ "$WIP" = "$ENTRY" ] || [ "$WLOC" != "$WANT" ]; then
            # A positive mismatch still triggers recovery. Missing data can
            # be a probe failure; recheck for late traffic before tearing down.
            if { [ -n "$WIP" ] && [ "$WIP" = "$ENTRY" ]; } || { [ -n "$WLOC" ] && [ "$WLOC" != "$WANT" ]; }; then
              journal "HEALTH_WITNESS_EXIT_MISMATCH"
            else
              journal "HEALTH_WITNESS_EXIT_UNAVAILABLE"
              if flow_recheck_before_recovery || health_wait_recovery_confirmation; then continue; fi
            fi
            if switch_exit; then continue; fi
            avoid_candidate; retry "exit unverified"
          fi
        fi
        if flow_recheck_before_recovery || health_wait_recovery_confirmation; then continue; fi
        retry "global TUN proof unverified"
      fi
      say "DEGRADED $MISSES 3"
      NEXT=$(($(uptime_s)+5))
    fi
    check_stop
  fi
  if [ -n "$B" ] && ! kill -0 "$B" 2>/dev/null; then wait "$B" 2>/dev/null || true; B=""; fi
  # Automatic selection does not run extra Xray probes during healthy playback.
  if [ -n "$L" ] && ! kill -0 "$L" 2>/dev/null; then wait "$L" 2>/dev/null || true; L=""; fi
  if [ "$MISSES" -eq 0 ] && [ "$SUPERVISED" = 1 ] && [ -z "$L" ] && [ -z "$B" ] && [ -f "$RUN/sub-request" ]; then
    printf '%s\n' RUNNING > "$RUN/sub-state"
    subscription_refresh &
    L=$!
  fi
  if [ "$MISSES" -eq 0 ] && [ "$SUPERVISED" = 1 ] && [ -z "$L" ] && [ -z "$B" ] && [ -f "$RUN/live-request" ]; then
    if optional_memory_ok 196608; then
      printf '%s\n' RUNNING > "$RUN/live-state"
      rm -f "$RUN/live-request"
      live_refresh &
      L=$!
    else
      printf '%s\n' FAILED > "$RUN/live-state"
      rm -f "$RUN/live-request"
      journal "LIVE_REFRESH_SKIPPED memory"
    fi
  fi
  if [ "$MISSES" -eq 0 ]; then
    SHORT="-"; if [ -n "$ID" ]; then SHORT=$(printf '%.10s' "$ID"); fi
    if [ "$FLOW_ACTIVE" = 1 ]; then
      say "ON_IPV4 $N ${LOC:--} ${COLO:--} ${PUB:--} $SLOT $SHORT P"
    else
      say "ON_IPV4 $N ${LOC:--} ${COLO:--} ${PUB:--} $SLOT $SHORT"
    fi
  fi
  sleep 2
done
exit 0
