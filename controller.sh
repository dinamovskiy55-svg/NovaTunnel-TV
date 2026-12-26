#!/bin/sh
# NovaTunnel TV 0.2: bounded IPv4 WARP trial for a rooted webOS TV.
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
case "${1:-status}" in
status)
  if [ -f "$RUN/stop" ]; then echo "STOP_REQUESTED"; elif [ -f "$RUN/state" ]; then cat "$RUN/state"; elif [ -f "$BASE/last-state" ]; then cat "$BASE/last-state"; else echo "OFF"; fi
  exit 0 ;;
stop)
  if [ -d "$RUN" ]; then touch "$RUN/stop"; echo "STOP_REQUESTED"; else echo "OFF"; fi
  exit 0 ;;
start)
  if ! mkdir "$RUN" 2>/dev/null; then echo "BUSY: stop or inspect current session"; exit 0; fi
  say STARTING
  nohup /bin/sh "$SELF" worker </dev/null > "$RUN/worker.log" 2>&1 &
  echo STARTING
  exit 0 ;;
worker) ;;
*) echo "ERROR: unknown action"; exit 1 ;;
esac
A="" X="" H="" P="" R1="" R2=""
FAIL="OFF"
cleanup() {
  trap - EXIT INT TERM HUP
  [ -z "$R1" ] || ip route del 0.0.0.0/1 dev "$TUN" || FAIL="ERROR: route cleanup failed"
  [ -z "$R2" ] || ip route del 128.0.0.0/1 dev "$TUN" || FAIL="ERROR: route cleanup failed"
  for PID in "$H" "$X" "$A"; do
    [ -z "$PID" ] || kill "$PID" 2>/dev/null || true
  done
  for PID in "$H" "$X" "$A"; do
    [ -z "$PID" ] || wait "$PID" 2>/dev/null || true
  done
  [ -z "$P" ] || ip route del "$PEER/32" via "$GW" dev "$IFACE" || FAIL="ERROR: peer route cleanup failed"
  printf '%s\n' "$FAIL" > "$BASE/last-state"
  # Only known files created by this controller.
  rm -f "$RUN/state" "$RUN/state.tmp" "$RUN/stop" "$RUN/worker.log"
  rmdir "$RUN" || true
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
die() { FAIL="ERROR: $*"; exit 1; }
check_stop() { [ ! -f "$RUN/stop" ] || exit 0; }
cd "$BASE" || die "controller directory unavailable"
for f in xray aether hev; do [ -x "$BASE/$f" ] || die "$f missing"; done
[ -s "$BASE/aether-masque.toml" ] || die "MASQUE identity missing"
[ "$(uname -m)" = aarch64 ] || die "unsupported architecture"
[ -c /dev/net/tun ] || die "TUN missing"
[ -x /usr/bin/nohup ] || die "nohup missing"
if ip link show "$TUN" >/dev/null 2>&1; then die "test TUN already exists"; fi
# Use current default route, not a hard-coded home address.
DEFAULT=$(ip -4 route show default)
[ "$(printf '%s\n' "$DEFAULT" | grep -c '^default ')" = 1 ] || die "expected one IPv4 default route"
GW=$(printf '%s\n' "$DEFAULT" | awk '{for(i=1;i<NF;i++)if($i=="via")print $(i+1)}')
IFACE=$(printf '%s\n' "$DEFAULT" | awk '{for(i=1;i<NF;i++)if($i=="dev")print $(i+1)}')
[ -n "$GW" ] && [ -n "$IFACE" ] || die "default route unsupported"
[ "$IFACE" = eth0 ] || die "alpha supports Ethernet only"
[ -z "$(ip -4 route show exact "$PEER/32")" ] || die "peer route already exists"
[ -z "$(ip -4 route show exact 0.0.0.0/1)" ] || die "existing split route"
[ -z "$(ip -4 route show exact 128.0.0.0/1)" ] || die "existing split route"
# Explicitly check local proxy ports before any route change.
if awk 'FNR>1 && ($2 ~ /:071B$/ || $2 ~ /:4968$/) && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6 2>/dev/null; then die "proxy port occupied"; fi
cat > "$BASE/chain.json" <<'JSON'
{"inbounds":[{"listen":"127.0.0.1","port":18792,"protocol":"socks","settings":{"auth":"noauth","udp":true}}],"outbounds":[{"protocol":"socks","settings":{"address":"127.0.0.1","port":1819}}]}
JSON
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
./xray run -test -c chain.json > xray.log 2>&1 || die "Xray config rejected"
ip route add "$PEER/32" via "$GW" dev "$IFACE" || die "peer route failed"
P=1
./aether --masque --peer "$PEER:500" --tls-verify --bind 127.0.0.1:1819 --masque-config "$BASE/aether-masque.toml" > aether.log 2>&1 &
A=$!
sleep 15
check_stop
kill -0 "$A" || die "Aether stopped"
./xray run -c chain.json >> xray.log 2>&1 &
X=$!
sleep 2
check_stop
kill -0 "$X" || die "Xray stopped"
TRACE=https://www.cloudflare.com/cdn-cgi/trace
curl -4fsS --noproxy "" --socks5-hostname 127.0.0.1:18792 --max-time 15 "$TRACE" | grep -q '^warp=on$' || die "proxy WARP proof failed"
check_stop
./hev hev.yml > hev.log 2>&1 &
H=$!
sleep 3
check_stop
kill -0 "$H" || die "Hev stopped"
ip link show "$TUN" >/dev/null || die "TUN missing"
ip route add 0.0.0.0/1 dev "$TUN" || die "first route failed"
R1=1
ip route add 128.0.0.0/1 dev "$TUN" || die "second route failed"
R2=1
ip route get 1.1.1.1 | grep -q "dev $TUN" || die "route proof failed"
curl -4fsS --noproxy '*' --max-time 15 "$TRACE" | grep -q '^warp=on$' || die "global WARP proof failed"
# Bounded lease: closing the app cannot leave a permanent tunnel.
N=120
while [ "$N" -gt 0 ]; do
  check_stop
  kill -0 "$A" && kill -0 "$X" && kill -0 "$H" || die "core exited"
  ip route get 1.1.1.1 | grep -q "dev $TUN" || die "route changed"
  say "ON_IPV4 $N"
  sleep 2
  N=$((N-2))
done
exit 0
