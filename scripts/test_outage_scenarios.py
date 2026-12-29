"""Run published controller monitoring loop on simulated clock/counters/endpoints.
No real VPN starts, routes, signals, credentials or external network access."""
from pathlib import Path
import tempfile, subprocess, os

SRC=Path("controller.sh").read_text()
trace="trace_ip() {"+SRC.split("trace_ip() {",1)[1].split("\n}",1)[0]+"\n}\n"
functions="prove() {"+SRC.split("\nprove() {",1)[1].split("\nrecord_exit() {",1)[0]
# Preserve real flow_read, but sandbox the sysfs counters and monotonic clock.
functions=functions.replace('/sys/class/net/$TUN/statistics/rx_bytes','$ROOT/rx_bytes')
functions=functions.replace("uptime_s() { awk '{print int($1)}' /proc/uptime; }",'uptime_s() { cat "$ROOT/clock"; }')
loop='BEGIN=$(uptime_s)'+SRC.rsplit('BEGIN=$(uptime_s)',1)[1]
HEADER=r'''
set -u
BASE="$ROOT"; RUN="$ROOT/run"; mkdir "$RUN"
echo 1000 > "$ROOT/clock"; echo 10000000 > "$ROOT/rx_bytes"
TUN=novatvtest; PEER=192.0.2.1; IFACE=eth0; NET='192.0.2.254 eth0'; TRACE=https://www.cloudflare.com/cdn-cgi/trace
SLOT=UA; WANT=UA; PUB=203.0.113.8; LOC=UA; EXIT_IP="$PUB"; ENTRY=203.0.113.9; COLO=KBP
ID=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; PORT=500; A=101; X=102; H=103
LEASE=0; SUPERVISED=1; START_UPTIME=996; B=""; L=""
log(){ printf '%s | %s\n' "$(cat "$ROOT/clock")" "$*" >> "$ROOT/events"; }
journal(){ log "J $*"; if [ "$CASE" = transient_witness ] && [ "$1" = HEALTH_WITNESS_EXIT_UNAVAILABLE ] && [ ! -f "$ROOT/transient" ]; then elapsed > "$ROOT/transient"; fi; }
say(){ log "S $*"; }
elapsed(){ echo "$(( $(cat "$ROOT/clock") - 1000 ))"; }
advance(){
  E=$(( $(elapsed)+$1 )); echo "$((1000+E))" > "$ROOT/clock"
  case "$CASE" in
    active|aether_crash|xray_crash|hev_crash|route_loss|peer_route|link_down|gateway_changed) RX=$((10000000+E*250000));;
    burst20) RX=$((10000000+E/20*3000000));;
    burst90) RX=$((10000000+E/90*12000000));;
    buffer_stall) RX=10000000; [ "$E" -lt 90 ] || RX=22000000;;
    relay_stall|relay_selective|tun_failure|entry_failure) T=$E; [ "$T" -le 70 ] || T=70; RX=$((10000000+T*250000));;
    mismatch_then_flow) T=$((E-62)); [ "$T" -ge 0 ] || T=0; RX=$((10000000+T*250000));;
    resume_at_witness|late_mismatch|late_route_loss) RX=10000000; if [ -f "$ROOT/resumed" ]; then RX=$((30000000+E*250000)); fi;;
    small_resume) RX=10000000; if [ -f "$ROOT/resumed" ]; then R=$((E-$(cat "$ROOT/resumed"))); [ "$R" -ge 0 ] || R=0; RX=$((10000000+R*100000)); fi;;
    missing_counter) rm -f "$ROOT/rx_bytes"; return 0;;
    *) RX=10000000;;
  esac
  printf '%s\n' "$RX" > "$ROOT/rx_bytes"
}
sleep(){ advance "$1"; }
network_path(){ if [ "$CASE" = gateway_changed ] && [ "$(elapsed)" -ge 80 ]; then echo '192.0.2.111 eth0'; else echo "$NET"; fi; }
local_link_state(){ if [ "$CASE" = link_down ] && [ "$(elapsed)" -ge 80 ]; then echo DOWN; else echo READY; fi; }
ip(){
  case "$*" in
   "route get 1.1.1.1") if { [ "$CASE" = route_loss ] && [ "$(elapsed)" -ge 80 ]; } || { [ "$CASE" = late_route_loss ] && [ -f "$ROOT/resumed" ]; }; then echo 'dev eth0'; else echo "dev $TUN"; fi;;
   "route get $PEER") if [ "$CASE" = peer_route ] && [ "$(elapsed)" -ge 80 ]; then echo "dev $TUN"; else echo "dev $IFACE"; fi;;
   *) log "UNEXPECTED ip $*"; return 1;;
  esac
}
kill(){
  # No real process is signalled in this harness.
  if [ "$1" != -0 ]; then log "UNEXPECTED signal"; return 1; fi
  if [ "$(elapsed)" -ge 80 ]; then
    case "$CASE:$2" in aether_crash:101|xray_crash:102|hev_crash:103) return 1;; esac
  fi
  return 0
}
check_stop(){
 if [ -f "$RUN/stop" ]; then log "STOP"; exit 0; fi
 if [ "$(elapsed)" -ge "$LIMIT" ]; then log "LIMIT"; exit 0; fi
}
cap_logs(){ :; }
record_exit(){ :; }
avoid_candidate(){ log "AVOID $ID"; }
retry(){ log "RETRY $*"; exit 21; }
die(){ log "DIE $*"; exit 22; }
switch_exit(){
 log "SWITCH requested"
 if [ "$CASE" = relay_selective ]; then
   touch "$ROOT/switched"; ID=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
   NEXT=$(( $(uptime_s)+60 )); MISSES=0; FIRST_MISS=0; MISMATCH_SEEN=0; flow_reset
   journal "EXIT_SWITCH_OK $SLOT"; return 0
 fi
 return 1
}
geo_json(){ python3 -c 'import json,sys; v=json.load(sys.stdin); print(v["ip"],v["country"])'; }
# curl follows the exact path/endpoint and returns timeout status 28, or
# controlled validated response. Virtual time advances by the configured timeout.
curl(){
 PATHK=tun; MAX=10; URL=""; NEXTARG=""
 for ARG in "$@"; do
   if [ "$NEXTARG" = max ]; then MAX="$ARG"; NEXTARG=""; continue; fi
   case "$ARG" in
    127.0.0.1:1819) PATHK=entry;;
    127.0.0.1:18792) PATHK=exit;;
    --max-time) NEXTARG=max;;
    https://*) URL="$ARG";;
   esac
 done
 KIND=trace; case "$URL" in *ipinfo.io*) KIND=geo;; *gstatic.com*) KIND=web204;; *firefox.com*) KIND=web200;; esac
 log "CURL $PATHK $KIND"
 E=$(elapsed); OK=0; COUNTRY=UA
 case "$CASE" in
  active|burst20|burst90|buffer_stall|relay_stall|entry_failure|resume_at_witness|small_resume|late_route_loss) [ "$PATHK" != entry ] || [ "$CASE" = entry_failure ] || OK=1;;
  late_mismatch) if [ "$PATHK" = entry ]; then OK=1; elif [ "$PATHK" = exit ]; then OK=1; COUNTRY=DE; fi;;
  relay_selective) if [ "$PATHK" = entry ] || [ -f "$ROOT/switched" ]; then OK=1; fi;;
  tun_failure) [ "$PATHK" = tun ] || OK=1;;
  transient_witness) if [ "$PATHK" = entry ]; then OK=1; elif [ -f "$ROOT/transient" ] && [ "$E" -ge "$(( $(cat "$ROOT/transient")+12 ))" ]; then OK=1; fi;;
  recover) if [ "$E" -ge 100 ] || [ "$PATHK" = entry ]; then OK=1; fi;;
  geo_only) case "$KIND" in web*) OK=1;; esac; [ "$PATHK" != entry ] || OK=1;;
  mismatch_then_flow) [ "$PATHK" = entry ] && COUNTRY=UA || COUNTRY=DE; OK=1;;
  fallback_geo) [ "$KIND" = trace ] && [ "$PATHK" = tun ] || OK=1;;
  stop_during_probe) touch "$RUN/stop";;
  missing_counter|aether_crash|xray_crash|hev_crash|route_loss|peer_route|link_down|gateway_changed) OK=1;;
 esac
 case "$CASE:$PATHK" in resume_at_witness:entry|late_mismatch:entry|late_route_loss:entry) touch "$ROOT/resumed";; small_resume:exit) # Only start incoming data during the passive sample after the witness timeout.
     echo "$((E+MAX))" > "$ROOT/resumed";; esac
 if [ "$OK" = 0 ]; then advance "$MAX"; return 28; fi
 advance 1
 case "$KIND" in
  trace) if [ "$PATHK" = entry ]; then printf 'ip=203.0.113.9\nloc=DE\nwarp=on\n'; else printf 'ip=203.0.113.8\nloc=%s\ncolo=KBP\nwarp=off\n' "$COUNTRY"; fi;;
  geo) printf '{"ip":"203.0.113.8","country":"%s"}\n' "$COUNTRY";;
  web204) printf 204;;
  web200) printf 'success\n200';;
 esac
}
'''
def run(case, limit=280):
    with tempfile.TemporaryDirectory() as tmp:
        result=subprocess.run(["sh","-c",HEADER+"\n"+trace+"\n"+functions+"\n"+loop],env=dict(os.environ,ROOT=tmp,CASE=case,LIMIT=str(limit)),text=True,capture_output=True,timeout=30)
        events=Path(tmp,"events").read_text().splitlines()
        assert "UNEXPECTED" not in "\n".join(events),(case,events)
        assert not result.stderr,(case,result.stderr)
        summary=[x for x in events if " | S ON_IPV4" not in x]
        return {"case":case,"rc":result.returncode,"curl":sum(" | CURL " in x for x in events),
                "passive":sum(" | S ON_IPV4" in x and x.endswith(" P") for x in events),
                "events":summary}
def assert_has(r,msg): assert any(msg in x for x in r["events"]),r
def assert_no(r,msg): assert not any(msg in x for x in r["events"]),r
cases={}
for c in ["active","burst20","burst90","relay_stall","relay_selective","tun_failure","entry_failure","recover","geo_only","mismatch_then_flow","fallback_geo","stop_during_probe","missing_counter","aether_crash","xray_crash","hev_crash","route_loss","peer_route","link_down","gateway_changed","resume_at_witness","small_resume","late_mismatch","late_route_loss","transient_witness"]:
    # The geo-only case first exhausts the existing 120s reachable grace,
    # then must complete the additional 30s confirmation and witness probes.
    cases[c]=run(c,limit=340 if c=="geo_only" else 280)
for c in ("active","burst20"):
    r=cases[c]; assert r["curl"]==0 and r["passive"]>0 and r["rc"]==0,r; assert_has(r,"HEALTH_DEFERRED_ACTIVE_TRAFFIC")
r=cases["relay_stall"]; assert_has(r,"HEALTH_RESUMED_IDLE"); assert_has(r,"HEALTH_MISS attempt=3"); assert_has(r,"HEALTH_WITNESS_ENTRY_OK"); assert_has(r,"HEALTH_WITNESS_EXIT_UNAVAILABLE"); assert_has(r,"RETRY exit unverified")
r=cases["relay_selective"]; assert_has(r,"EXIT_SWITCH_OK UA"); assert_no(r,"RETRY "); assert r["rc"]==0,r
r=cases["tun_failure"]; assert_has(r,"RETRY global TUN proof unverified"); assert_no(r,"SWITCH requested")
r=cases["entry_failure"]; assert_has(r,"RETRY WARP entry unverified"); assert_no(r,"SWITCH requested")
r=cases["recover"]; assert_has(r,"HEALTH_RESTORED"); assert_no(r,"SWITCH requested")
r=cases["geo_only"]; assert_has(r,"HEALTH_WEB_OK_GEO_UNVERIFIED"); assert_has(r,"HEALTH_RECOVERY_REQUIRED no_grace"); assert_has(r,"RETRY exit unverified"); assert_has(r,"HEALTH_RECOVERY_CONFIRM_WAIT"); assert_has(r,"HEALTH_RECOVERY_CONFIRMED"); assert r["rc"]==21,r
r=cases["mismatch_then_flow"]; assert_has(r,"HEALTH_MISS attempt=3 primary_unavailable=0"); assert_has(r,"HEALTH_WITNESS_EXIT_MISMATCH")
r=cases["fallback_geo"]; assert_has(r,"HEALTH_FALLBACK_SAME_EXIT"); assert_no(r,"RETRY ")
r=cases["stop_during_probe"]; assert_has(r,"STOP"); assert_no(r,"SWITCH requested")
r=cases["missing_counter"]; assert r["curl"]>0 and r["passive"]==0; assert_no(r,"RETRY ")
for c,reason in [("aether_crash","RETRY Aether exited"),("xray_crash","RETRY Xray exited"),("hev_crash","RETRY Hev exited"),("route_loss","DIE route changed"),("peer_route","RETRY peer route changed"),("link_down","RETRY local network unavailable"),("gateway_changed","RETRY local network changed")]:
    r=cases[c]; assert_has(r,reason); assert r["curl"]==0,r
# Previously reproduced false disconnects must now stay on the same tunnel.
r=cases["burst90"]; assert_has(r,"HEALTH_BUFFER_WINDOW seconds=100"); assert_has(r,"HEALTH_DEFERRED_ACTIVE_TRAFFIC"); assert_no(r,"SWITCH requested"); assert_no(r,"RETRY "); assert r["rc"]==0,r
for c in ("resume_at_witness","small_resume"):
    r=cases[c]; assert_has(r,"HEALTH_LATE_TRAFFIC_PRESERVED"); assert_no(r,"SWITCH requested"); assert_no(r,"RETRY "); assert r["rc"]==0,r
r=cases["late_mismatch"]; assert_has(r,"HEALTH_WITNESS_EXIT_MISMATCH"); assert_no(r,"HEALTH_LATE_TRAFFIC_PRESERVED"); assert_has(r,"RETRY exit unverified")
r=cases["late_route_loss"]; assert_no(r,"HEALTH_LATE_TRAFFIC_PRESERVED"); assert_has(r,"RETRY exit unverified")
r=cases["transient_witness"]; assert_has(r,"HEALTH_WITNESS_EXIT_UNAVAILABLE"); assert_has(r,"HEALTH_RECOVERY_CONFIRM_WAIT"); assert_has(r,"HEALTH_RESTORED"); assert_no(r,"SWITCH requested"); assert_no(r,"RETRY ")
r=cases["relay_stall"]; assert_has(r,"HEALTH_RECOVERY_CONFIRM_WAIT"); assert_has(r,"HEALTH_RECOVERY_CONFIRMED")
# The extended buffering allowance is bounded: a genuine stall is recovered.
cases["buffer_stall"]=run("buffer_stall",limit=380)
r=cases["buffer_stall"]; assert_has(r,"HEALTH_BUFFER_WINDOW seconds=100"); assert_has(r,"HEALTH_RESUMED_IDLE"); assert_has(r,"RETRY exit unverified")

for key in cases:
    r=cases[key]; print(f'{key}: rc={r["rc"]} probes={r["curl"]} passive={r["passive"]}')
    for event in r["events"]:
        if ("HEALTH_MISS" in event or "DEFERRED_ACTIVE" in event or "RESUMED_IDLE" in event or "WEB_OK" in event or "WITNESS" in event or "RETRY" in event or "DIE" in event or "SWITCH" in event or "FALLBACK_SAME" in event or "RESTORED" in event): print(" ",event)
print(f"{len(cases)} outage scenarios passed")
