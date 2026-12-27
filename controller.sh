#!/bin/sh
# NovaTunnel TV 0.7.4: bundled upgrades and bounded recovery and route-verified health.
# No boot hooks, no firewall/DNS/IPv6 changes, no arbitrary command inputs.
set -u
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
umask 077
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
SELF="$BASE/controller.sh"
PEER=162.159.198.2
TUN=novatvtest
[ "$(id -u)" = 0 ] || { echo "ERROR: root required"; exit 1; }
[ -d "$BASE" ] || { echo "ERROR: install controller first"; exit 1; }
say() { printf '%s\n' "$*" > "$RUN/state.tmp" && mv "$RUN/state.tmp" "$RUN/state"; }
valid_slot() { case "$1" in 00|[A-Z][A-Z]) return 0;; *) return 1;; esac; }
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
case "${1:-status}" in
version)
  echo 0.7.4
  exit 0 ;;
catalog)
  echo '00|0'
  echo 'BACKEND|0.7.4'
  echo 'HEALTH|1'
  if [ -s "$BASE/countries.json" ]; then "$BASE/catalog-tool" list "$BASE/countries.json"; fi
  exit 0 ;;
health)
  SLOT="${2:-}"
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || { echo "ERROR: choose country"; exit 0; }
  [ -s "$BASE/countries.json" ] || { echo "ERROR: catalog missing"; exit 0; }
  "$BASE/catalog-tool" health "$BASE/countries.json" "$SLOT" "$BASE/health-v2.tsv" || echo "ERROR: health list unavailable"
  exit 0 ;;
scan)
  SLOT="${2:-}"
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || { echo "ERROR: choose country"; exit 0; }
  [ -s "$BASE/countries.json" ] || { echo "ERROR: catalog missing"; exit 0; }
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop VPN first"; exit 0; fi
  say "SCANNING $SLOT 0 0"
  nohup /bin/sh "$SELF" scan-worker "$SLOT" </dev/null > "$RUN/worker.log" 2>&1 &
  echo "SCANNING $SLOT 0 0"
  exit 0 ;;
prune)
  SLOT="${2:-}"
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || { echo "ERROR: choose country"; exit 0; }
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop VPN first"; exit 0; fi
  say PRUNING
  printf '%s\n' "$$" > "$RUN/pid"
  trap 'rm -f "$RUN/pruned.json" "$RUN/state" "$RUN/pid" "$RUN/stop" "$RUN/state.tmp"; rmdir "$RUN" 2>/dev/null || true' EXIT
  trap 'exit 1' INT TERM HUP
  N=$("$BASE/catalog-tool" prune "$BASE/countries.json" "$SLOT" "$BASE/health-v2.tsv" "$RUN/pruned.json") || { echo "ERROR: cannot prune (catalog must remain nonempty)"; exit 0; }
  case "$N" in ''|*[!0-9]*) echo "ERROR: invalid prune result"; exit 0;; esac
  if [ "$N" -gt 0 ]; then
    cp "$BASE/countries.json" "$BASE/countries.before-prune.new" && mv "$BASE/countries.before-prune.new" "$BASE/countries.before-prune.json" && mv "$RUN/pruned.json" "$BASE/countries.json" || { echo "ERROR: catalog update failed"; exit 0; }
  fi
  echo "PRUNED $N"
  exit 0 ;;
scan-worker)
  [ -d "$RUN" ] || exit 1
  SLOT="${2:-}"
  valid_slot "$SLOT" && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] || exit 1
  printf '%s\n' "$$" > "$RUN/pid" ;;
refresh-list)
  [ -x "$BASE/catalog-tool" ] || { echo "ERROR: catalog helper missing"; exit 0; }
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop VPN first"; exit 0; fi
  say REFRESHING
  nohup /bin/sh "$SELF" refresh-worker </dev/null > "$RUN/worker.log" 2>&1 &
  echo REFRESHING
  exit 0 ;;
refresh-worker)
  [ -d "$RUN" ] || exit 1
  printf '%s\n' "$$" > "$RUN/pid"
  RESULT="ERROR: list download or parse failed"
  finish_refresh() {
    printf '%s\n' "$RESULT" > "$BASE/last-state"
    rm -f "$RUN/links.txt" "$RUN/countries.new" "$RUN/pid" "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log"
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
speed)
  # Explicit bounded parallel transfers; never fall back to a direct connection.
  MODE="${2:-full}"
  case "$MODE" in quick) STREAMS=2; BYTES=2500000;; full) STREAMS=4; BYTES=5000000;; *) echo "SPEED_ERROR: invalid mode"; exit 0;; esac
  BEFORE=$(/bin/sh "$SELF" status)
  case "$BEFORE" in ON_IPV4\ *) ;; *) echo "SPEED_ERROR: VPN is not verified"; exit 0;; esac
  SESSION=$(cat "$RUN/healthy-since" 2>/dev/null) || { echo "SPEED_ERROR: session unavailable"; exit 0; }
  case "$SESSION" in ''|*[!0-9]*) echo "SPEED_ERROR: session unavailable"; exit 0;; esac
  KEY=$(printf '%s\n' "$BEFORE" | awk 'NF==7 {print $7}')
  printf '%s\n' "$KEY" | grep -Eq '^([0-9a-f]{10}|-)$' || { echo "SPEED_ERROR: relay unavailable"; exit 0; }
  LOCK="$BASE/.speed-lock"
  mkdir "$LOCK" 2>/dev/null || { echo "SPEED_ERROR: another measurement is active"; exit 0; }
  TMP=""; PIDS=""
  finish_speed(){
    trap - EXIT INT TERM HUP
    for p in $PIDS; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
    if [ -n "$TMP" ]; then rm -f "$TMP"/result-*; rmdir "$TMP" 2>/dev/null || true; fi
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
    curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --proto '=https' --max-time 15 --max-filesize "$BYTES" -H 'Cache-Control: no-cache' -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' "https://speed.cloudflare.com/__down?bytes=$BYTES" > "$TMP/result-$I" 2>/dev/null &
    PIDS="$PIDS $!"
    I=$((I+1))
  done
  FAILED=0
  for p in $PIDS; do wait "$p" || FAILED=1; done
  PIDS=""
  END=$(clock_cs)
  case "$END" in ''|*[!0-9]*) echo "SPEED_ERROR: timer unavailable"; exit 0;; esac
  AFTER=$(/bin/sh "$SELF" status)
  case "$AFTER" in ON_IPV4\ *) ;; *) echo "SPEED_ERROR: connection changed"; exit 0;; esac
  [ "$SESSION" = "$(cat "$RUN/healthy-since" 2>/dev/null)" ] && [ "$(printf '%s\n' "$BEFORE" | cut -d' ' -f3-)" = "$(printf '%s\n' "$AFTER" | cut -d' ' -f3-)" ] || { echo "SPEED_ERROR: connection changed"; exit 0; }
  [ "$FAILED" = 0 ] || { echo "SPEED_ERROR: download incomplete or timed out"; exit 0; }
  # Aggregate bytes divided by elapsed wall time, not the sum of individual rates.
  # All streams must return HTTP 200 and their entire expected payload.
  RATE=$(awk -v bytes="$BYTES" -v streams="$STREAMS" -v elapsed="$((END-START))" 'NF==3 && $1==200 && $2==bytes && $3>0 {ok++; total+=$2} END {if(NR==streams&&ok==streams&&elapsed>0){n=int(total*8/elapsed/1000+0.5);if(n>0&&n<=100000) print n}}' "$TMP"/result-*)
  [ -n "$RATE" ] || { echo "SPEED_ERROR: invalid response"; exit 0; }
  printf 'SPEED|%s|%s|%s|%s\n' "$KEY" "$RATE" "$STREAMS" "$((STREAMS*BYTES/1000000))"
  exit 0 ;;
traffic)
  S=$(/bin/sh "$SELF" status)
  case "$S" in ON_IPV4\ *) ;; *) echo 'TRAFFIC_ERROR'; exit 0;; esac
  RX=$(cat "/sys/class/net/$TUN/statistics/rx_bytes" 2>/dev/null) || exit 0
  TX=$(cat "/sys/class/net/$TUN/statistics/tx_bytes" 2>/dev/null) || exit 0
  case "$RX:$TX" in *[!0-9:]*|:*|*:) echo 'TRAFFIC_ERROR'; exit 0;; esac
  # On a userspace TUN, RX is injected into the kernel (download).
  printf 'TRAFFIC|%s|%s\n' "$RX" "$TX"
  exit 0 ;;
status)
  if [ -d "$RUN" ]; then
    if [ -f "$RUN/pid" ]; then
      read -r PID < "$RUN/pid"
      case "$PID" in ''|*[!0-9]*) echo "ERROR: invalid worker state"; exit 0;; esac
      if ! kill -0 "$PID" 2>/dev/null; then echo "ERROR: worker stopped; inspect routes before restart"; exit 0; fi
    fi
    if [ -f "$RUN/stop" ]; then echo "STOP_REQUESTED"; elif [ -f "$RUN/state" ]; then cat "$RUN/state"; else echo "STARTING"; fi
  elif [ -f "$BASE/last-state" ]; then cat "$BASE/last-state"; else echo "OFF"; fi
  exit 0 ;;
stop)
  if [ -d "$RUN" ]; then touch "$RUN/stop"; echo "STOP_REQUESTED"
  else
    if ip link show "$TUN" >/dev/null 2>&1 || [ -n "$(ip -4 route show exact 0.0.0.0/1)" ] || [ -n "$(ip -4 route show exact 128.0.0.0/1)" ] || [ -n "$(ip -4 route show exact "$PEER/32")" ]; then
      echo "ERROR: inspect remaining routes through SSH"
    else
      rm -f "$BASE/last-state"
      echo "OFF"
    fi
  fi
  exit 0 ;;
start|start-long)
  LEASE=120
  [ "$1" != start-long ] || LEASE=0
  SLOT="${2:-00}"
  PIN="${3:-}"
  valid_slot "$SLOT" || { echo "ERROR: invalid server slot"; exit 0; }
  if [ -n "$PIN" ]; then
    [ "$1" = start-long ] && [ "$SLOT" != 00 ] && [ "$SLOT" != AA ] && printf '%s\n' "$PIN" | grep -Eq '^[0-9a-f]{10}$' || { echo "ERROR: invalid manual selection"; exit 0; }
  fi
  if [ "$SLOT" != 00 ] && [ ! -s "$BASE/countries.json" ]; then echo "ERROR: server missing"; exit 0; fi
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop or inspect current session"; exit 0; fi
  if [ -n "$PIN" ]; then
    printf '%s\n' "$PIN" > "$RUN/pin" || { rm -f "$RUN/pin"; rmdir "$RUN"; echo "ERROR: cannot save selection"; exit 0; }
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
  printf '%s\n' "$$" > "$RUN/pid"
  RESULT="ERROR: recovery supervisor stopped"
  finish_supervisor() {
    printf '%s\n' "$RESULT" > "$BASE/last-state"
    rm -f "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log" "$RUN/pid" "$RUN/session-result" "$RUN/healthy-since" "$RUN/avoid" "$RUN/last-failed" "$RUN/pin"
    rmdir "$RUN" || true
  }
  trap finish_supervisor EXIT
  trap 'touch "$RUN/stop"' INT TERM HUP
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
    # Worker finished network cleanup before requesting a retry.
    if [ -f "$RUN/stop" ]; then RESULT=OFF; break; fi
    if [ -s "$RUN/healthy-since" ]; then
      read -r SINCE < "$RUN/healthy-since"
      NOW=$(awk '{print int($1)}' /proc/uptime)
      case "$NOW:$SINCE" in *[!0-9:]*|:*|*:) ;; *) if [ "$((NOW-SINCE))" -ge 300 ]; then RETRIES=0; rm -f "$RUN/avoid"; if [ -s "$RUN/last-failed" ]; then cp "$RUN/last-failed" "$RUN/avoid"; fi; fi;; esac
    fi
    RETRIES=$((RETRIES+1))
    if [ "$RETRIES" -gt 3 ]; then if [ -f "$RUN/pin" ]; then RESULT="ERROR: selected server unavailable; choose another or automatic"; else RESULT="ERROR: automatic reconnect exhausted"; fi; break; fi
    DELAY=$((RETRIES*10))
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
  if [ "${4:-}" != supervised ]; then printf '%s\n' "$$" > "$RUN/pid"; fi ;;
*) echo "ERROR: unknown action"; exit 1 ;;
esac
A="" X="" H="" P="" R1="" R2=""
FAIL="OFF"
ACTION="$1"
SUPERVISED=0
[ "${4:-}" != supervised ] || SUPERVISED=1
remove_route() {
  DEST="$1"; shift
  CURRENT=$(ip -4 route show exact "$DEST") || return 1
  [ -n "$CURRENT" ] || return 0
  case " $CURRENT " in *" $* "*) ip route del "$DEST" "$@" ;; *) return 1 ;; esac
}
cleanup() {
  trap - EXIT INT TERM HUP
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
  rm -f "$RUN"/candidate-*.json "$RUN"/candidate-*.meta
  if [ "$SUPERVISED" = 1 ]; then
    printf '%s\n' "$FAIL" > "$RUN/session-result"
  else
    printf '%s\n' "$FAIL" > "$BASE/last-state"
    rm -f "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log" "$RUN/pid"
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
cd "$BASE" || die "controller directory unavailable"
for f in xray aether hev; do [ -x "$BASE/$f" ] || die "$f missing"; done
[ -s "$BASE/aether-masque.toml" ] || die "MASQUE identity missing"
case "$(uname -m)" in aarch64|armv7l|armv7) ;; *) die "unsupported architecture";; esac
[ -c /dev/net/tun ] || die "TUN missing"
[ -x /usr/bin/nohup ] || die "nohup missing"
if ip link show "$TUN" >/dev/null 2>&1; then die "test TUN already exists"; fi
# Resolve active physical route at every start/retry.
NET=$(network_path) || retry "LAN or Wi-Fi IPv4 route unavailable"
GW=${NET%% *}
IFACE=${NET#* }
[ -z "$(ip -4 route show exact "$PEER/32")" ] || die "peer route already exists"
[ -z "$(ip -4 route show exact 0.0.0.0/1)" ] || die "existing split route"
[ -z "$(ip -4 route show exact 128.0.0.0/1)" ] || die "existing split route"
# Explicitly check local proxy ports before any route change.
if awk 'FNR>1 && ($2 ~ /:071B$/ || $2 ~ /:4968$/) && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then die "proxy port occupied"; fi
# Health scans use the same WARP -> VLESS chain as normal connections,
# but never create a TUN or change the TV's routing table.
if [ "$1" = scan-worker ]; then
  [ -x "$BASE/catalog-tool" ] || die "catalog helper missing"
  TOTAL=$("$BASE/catalog-tool" scan-prepare "$BASE/countries.json" "$SLOT" "$BASE/health-v2.tsv" "$RUN") || die "no servers to scan"
  case "$TOTAL" in ''|*[!0-9]*) die "invalid scan count";; esac
  [ "$TOTAL" -ge 1 ] && [ "$TOTAL" -le 20 ] || die "invalid scan count"
  DONE=0
  say "SCANNING $SLOT $DONE $TOTAL"
  ./aether --masque --peer "$PEER:500" --tls-verify --bind 127.0.0.1:1819 --masque-config "$BASE/aether-masque.toml" > aether.log 2>&1 &
  A=$!
  sleep 15
  check_stop
  TRACE=https://www.cloudflare.com/cdn-cgi/trace
  GOOGLE=https://connectivitycheck.gstatic.com/generate_204
  MOZILLA=https://detectportal.firefox.com/success.txt
  # Each request uses the explicit SOCKS chain and normal certificate validation.
  # No redirect, no cached page, bounded response size and timeout.
  fetch_probe() {
    curl -4fsS --noproxy "" --socks5-hostname "127.0.0.1:$1" --max-time 8 --max-filesize 65536 -H 'Cache-Control: no-cache' -w '\n%{http_code} %{time_total}\n' "$2"
  }
  read_probe() {
    META=$(printf '%s\n' "$1" | tail -n 1)
    CODE=$(printf '%s\n' "$META" | awk '{print $1}')
    LATENCY=$(printf '%s\n' "$META" | awk '$2 ~ /^[0-9]+\.[0-9]+$/ {n=int($2*1000+0.5);if(n<1)n=1;if(n<=30000)print n}')
    [ -n "$LATENCY" ]
  }
  trace_fields() {
    PROBE_IP=$(printf '%s\n' "$1" | grep -E '^ip=([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 | cut -d= -f2)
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
  # Negative results require a healthy reference path to all three endpoints.
  reference_all() {
    check_stop
    entry_probe || return 1
    check_stop
    google_probe 1819 || return 1
    check_stop
    mozilla_probe 1819
  }
  entry_probe || die "WARP entry unavailable; no servers marked failed"
  add_hit() {
    HITS=$((HITS+1))
    TIMES="$TIMES $LATENCY"
  }
  # Two independent Xray starts, not just repeated requests on one session.
  probe_round() {
    ROUND_GEO=0; ROUND_WEB=0
    check_stop
    ./xray run -test -c "$C" > xray.log 2>&1 || return 1
    ./xray run -c "$C" >> xray.log 2>&1 &
    X=$!
    sleep 2
    check_stop
    if kill -0 "$X" 2>/dev/null; then
      TRIES=$((TRIES+1))
      D=$(fetch_probe 18792 "$TRACE") || D=""
      if read_probe "$D" && [ "$CODE" = 200 ] && trace_fields "$D"; then
        add_hit
        if [ "$PROBE_IP" != "$ENTRY" ] && [ "$PROBE_LOC" = "$WANT" ]; then ROUND_GEO=1; else GEO_MISMATCH=1; fi
      fi
      check_stop
      TRIES=$((TRIES+1))
      if google_probe 18792; then add_hit; ROUND_WEB=1; fi
      check_stop
      TRIES=$((TRIES+1))
      if mozilla_probe 18792; then add_hit; ROUND_WEB=1; fi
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
    if [ "$GOOD_ROUNDS" -eq 2 ] && [ "$LOCAL_ERROR" -eq 0 ]; then
      RESULT=OK
    elif [ "$HITS" -eq 0 ] && [ "$TRIES" -eq 6 ] && [ "$LOCAL_ERROR" -eq 0 ] && [ "$BEFORE" = 1 ] && [ "$AFTER" = 1 ]; then
      RESULT=FAIL
    fi
    MS=0
    if [ "$HITS" -gt 0 ]; then
      MS=$(printf '%s\n' $TIMES | sort -n | awk '{a[NR]=$1} END{if(NR%2)print a[(NR+1)/2];else print int((a[NR/2]+a[NR/2+1])/2+0.5)}')
    fi
  }
  for C in "$RUN"/candidate-*.json; do
    check_stop
    [ -s "$C" ] || continue
    read -r WANT ID < "${C%.json}.meta" || die "invalid candidate"
    [ "$WANT" = "$SLOT" ] || die "invalid candidate country"
    printf '%s\n' "$ID" | grep -Eq '^[0-9a-f]{64}$' || die "invalid candidate identifier"
    BEFORE=0; AFTER=0; HITS=0; TRIES=0; GOOD_ROUNDS=0; LOCAL_ERROR=0; GEO_MISMATCH=0; TIMES=""
    if reference_all; then BEFORE=1; else entry_probe || die "WARP entry lost; scan interrupted"; fi
    probe_round || LOCAL_ERROR=1
    check_stop
    entry_probe || die "WARP entry lost; scan interrupted"
    probe_round || LOCAL_ERROR=1
    check_stop
    # Never label a relay dead when the shared reference path is unavailable.
    [ "$(network_path)" = "$NET" ] || die "local network changed; scan interrupted"
    if [ "$HITS" -eq 0 ] && [ "$BEFORE" = 1 ]; then
      if reference_all; then AFTER=1; else entry_probe || die "WARP entry lost; scan interrupted"; fi
    fi
    classify_scan
    REASON=ENDPOINT
    if [ "$RESULT" = OK ]; then REASON=OK
    elif [ "$RESULT" = FAIL ]; then REASON=NO_RESPONSE
    elif [ "$LOCAL_ERROR" = 1 ]; then REASON=LOCAL
    elif [ "$GEO_MISMATCH" = 1 ]; then REASON=GEO
    elif [ "$HITS" = 0 ]; then REASON=REFERENCE; fi
    check_stop
    AT=$(date +%s)
    case "$AT" in ''|*[!0-9]*) die "clock unavailable";; esac
    printf '%s %s %s %s %s %s %s\n' "$ID" "$RESULT" "$MS" "$AT" "$HITS" "$TRIES" "$REASON" >> "$BASE/health-v2.tsv" || die "cannot save result"
    DONE=$((DONE+1))
    say "SCANNING $SLOT $DONE $TOTAL"
  done
  exit 0
fi
# WARP-only remains a separate explicit choice.
if [ "$SLOT" = 00 ]; then
cat > "$RUN/candidate-0.json" <<'JSON'
{"inbounds":[{"listen":"127.0.0.1","port":18792,"protocol":"socks","settings":{"auth":"noauth","udp":true}}],"outbounds":[{"tag":"warp","protocol":"socks","settings":{"address":"127.0.0.1","port":1819}}]}
JSON
else
  [ -x "$BASE/catalog-tool" ] || die "catalog helper missing"
  if [ -f "$RUN/pin" ]; then
    read -r PIN < "$RUN/pin" || die "manual server selection unreadable"
    "$BASE/catalog-tool" prepare "$BASE/countries.json" "$SLOT" "$RUN" "$BASE/preferred-$SLOT" "$PIN" || die "selected server missing or ambiguous; choose another or automatic"
  else
    "$BASE/catalog-tool" prepare "$BASE/countries.json" "$SLOT" "$RUN" "$BASE/preferred-$SLOT" || die "no compatible servers for country"
  fi
fi
cat > "$BASE/hev.yml" <<'YAML'
tunnel:
  name: novatvtest
  mtu: 1500
  ipv4: 198.18.0.1
socks5:
  address: 127.0.0.1
  port: 18792
  udp: 'udp'
YAML
check_stop
ip route add "$PEER/32" via "$GW" dev "$IFACE" || die "peer route failed"
P=1
./aether --masque --peer "$PEER:500" --tls-verify --bind 127.0.0.1:1819 --masque-config "$BASE/aether-masque.toml" > aether.log 2>&1 &
A=$!
sleep 15
check_stop
kill -0 "$A" || retry "Aether stopped"
TRACE=https://www.cloudflare.com/cdn-cgi/trace
ENTRY_DATA=$(curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 15 "$TRACE") || retry "entry WARP unreachable"
printf '%s\n' "$ENTRY_DATA" | grep -q '^warp=on$' || retry "entry WARP proof failed"
ENTRY=$(printf '%s\n' "$ENTRY_DATA" | grep '^ip=' | head -n 1 | cut -d= -f2)
[ -n "$ENTRY" ] || retry "entry IP missing"
FOUND="" WANT="" ID=""
for C in "$RUN"/candidate-*.json; do
  check_stop
  [ -s "$C" ] || continue
  say "SELECTING $SLOT"
  if [ "$SLOT" != 00 ]; then
    read -r WANT ID < "${C%.json}.meta" || continue
    valid_slot "$WANT" || continue
  fi
  ./xray run -test -c "$C" > xray.log 2>&1 || { avoid_candidate; continue; }
  ./xray run -c "$C" >> xray.log 2>&1 &
  X=$!
  sleep 2
  if kill -0 "$X" 2>/dev/null; then
    EXIT_DATA=$(curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --max-time 10 "$TRACE") || EXIT_DATA=""
    EXIT_IP=$(printf '%s\n' "$EXIT_DATA" | grep -E '^ip=([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 | cut -d= -f2)
    EXIT_LOC=$(printf '%s\n' "$EXIT_DATA" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
    if [ -n "$EXIT_IP" ]; then
      if [ "$SLOT" = 00 ]; then
        if printf '%s\n' "$EXIT_DATA" | grep -q '^warp=on$'; then FOUND=1; break; fi
      elif [ "$EXIT_IP" != "$ENTRY" ] && [ "$EXIT_LOC" = "$WANT" ]; then
        FOUND=1; break
      fi
    fi
  fi
  kill "$X" 2>/dev/null || true
  wait "$X" 2>/dev/null || true
  X=""
  avoid_candidate
done
[ -n "$FOUND" ] || { if [ -f "$RUN/pin" ]; then retry "selected server unavailable"; else retry "no tested exit succeeded"; fi; }
check_stop
./hev hev.yml > hev.log 2>&1 &
H=$!
sleep 3
check_stop
kill -0 "$H" || retry "Hev stopped"
ip link show "$TUN" >/dev/null || die "TUN missing"
ip route add 0.0.0.0/1 dev "$TUN" || die "first route failed"
R1=1
ip route add 128.0.0.0/1 dev "$TUN" || die "second route failed"
R2=1
[ "$(network_path)" = "$NET" ] || retry "local network changed"
ip route get 1.1.1.1 | grep -Eq " dev $TUN( |$)" || die "route proof failed"
# HTTPS proof checks IPv4 routing and reports only validated public metadata.
prove() {
  DATA=$(curl -4fsS --noproxy '*' --max-time 10 "$TRACE") || return 1
  NEW_LOC=$(printf '%s\n' "$DATA" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
  NEW_COLO=$(printf '%s\n' "$DATA" | grep -E '^colo=[A-Z]{3}$' | head -n 1 | cut -d= -f2)
  NEW_PUB=$(printf '%s\n' "$DATA" | grep -E '^ip=([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 | cut -d= -f2)
  [ -n "$NEW_PUB" ] || return 1
  if [ "$SLOT" = 00 ]; then
    printf '%s\n' "$DATA" | grep -q '^warp=on$' || return 1
  else
    [ "$NEW_LOC" = "$WANT" ] && [ "$NEW_PUB" != "$ENTRY" ] || return 1
    if [ "$NEW_PUB" != "$EXIT_IP" ]; then
      # Accept rotation only if the new global exit agrees with the actual proxy.
      E=$(curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:1819 --max-time 10 "$TRACE") || return 1
      printf '%s\n' "$E" | grep -q '^warp=on$' || return 1
      FRESH_ENTRY=$(printf '%s\n' "$E" | grep -E '^ip=([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 | cut -d= -f2)
      [ -n "$FRESH_ENTRY" ] && [ "$NEW_PUB" != "$FRESH_ENTRY" ] || return 1
      S=$(curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --max-time 10 "$TRACE") || return 1
      S_IP=$(printf '%s\n' "$S" | grep -E '^ip=([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 | cut -d= -f2)
      S_LOC=$(printf '%s\n' "$S" | grep -E '^loc=[A-Z]{2}$' | head -n 1 | cut -d= -f2)
      [ "$S_IP" = "$NEW_PUB" ] && [ "$S_LOC" = "$WANT" ] || return 1
      ENTRY="$FRESH_ENTRY"
      EXIT_IP="$NEW_PUB"
    fi
  fi
  LOC="$NEW_LOC"; COLO="$NEW_COLO"; PUB="$NEW_PUB"
  return 0
}
uptime_s() { awk '{print int($1)}' /proc/uptime; }
prove || { avoid_candidate; retry "global exit proof failed"; }
if [ "$SLOT" != 00 ]; then printf '%s\n' "$ID" > "$BASE/preferred-$SLOT"; fi
BEGIN=$(uptime_s)
case "$BEGIN" in ''|*[!0-9]*) die "monotonic clock unavailable";; esac
if [ "$SUPERVISED" = 1 ]; then printf '%s\n' "$BEGIN" > "$RUN/healthy-since"; fi
NEXT=$((BEGIN+30))
MISSES=0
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
  if ! kill -0 "$A" || ! kill -0 "$X" || ! kill -0 "$H"; then avoid_candidate; retry "core exited"; fi
  # Release only our original routes, then retry with a new snapshot.
  [ "$(network_path)" = "$NET" ] || retry "local network changed"
  ip route get 1.1.1.1 | grep -Eq " dev $TUN( |$)" || die "route changed"
  ip route get "$PEER" | grep -Eq " dev $IFACE( |$)" || retry "peer route changed"
  if [ "$NOW" -ge "$NEXT" ]; then
    if [ "$MISSES" -eq 0 ]; then say CHECKING; fi
    if prove; then
      MISSES=0
      NEXT=$(($(uptime_s)+30))
    else
      check_stop
      MISSES=$((MISSES+1))
      if [ "$MISSES" -ge 3 ]; then avoid_candidate; retry "periodic exit proof failed three times"; fi
      say "DEGRADED $MISSES 3"
      NEXT=$(($(uptime_s)+5))
    fi
    check_stop
  fi
  if [ "$MISSES" -eq 0 ]; then
    SHORT="-"; if [ -n "$ID" ]; then SHORT=$(printf '%.10s' "$ID"); fi
    say "ON_IPV4 $N ${LOC:--} ${COLO:--} ${PUB:--} $SLOT $SHORT"
  fi
  sleep 2
done
exit 0
