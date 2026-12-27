"""Read-only controller hot-path regression tests, no real TUN or routes."""
import os
import pathlib
import tempfile
import subprocess
import unittest

SOURCE=pathlib.Path("controller.sh").read_text()
class MonitorTest(unittest.TestCase):
    def test_status_and_traffic(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)
            base=p/"base"; base.mkdir()
            run=base/"run"; run.mkdir()
            stats=p/"stats"; stats.mkdir()
            s=SOURCE.replace("BASE=/var/lib/novatunnel-tv","BASE="+str(base)).replace('$(id -u)',"0").replace('/sys/class/net/$TUN/statistics/',str(stats)+"/")
            script=p/"controller.sh";script.write_text(s)
            def call(a):
                return subprocess.check_output(["sh",str(script),a],text=True).strip()
            (run/"pid").write_text(str(os.getpid())+"\n")
            (run/"state").write_text("ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789\n")
            (stats/"rx_bytes").write_text("12000000\n")
            (stats/"tx_bytes").write_text("1000000\n")
            self.assertEqual(call("status"),"ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789")
            self.assertEqual(call("traffic"),"TRAFFIC|12000000|1000000")
            self.assertEqual(call("snapshot"),"SNAPSHOT|ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789\nTRAFFIC|12000000|1000000")
            if pathlib.Path("/proc/sys/kernel/random/boot_id").exists():
                boot=pathlib.Path("/proc/sys/kernel/random/boot_id").read_text().strip()
                ticks=pathlib.Path(f"/proc/{os.getpid()}/stat").read_text().rsplit(") ",1)[1].split()[19]
                (run/"owner").write_text(f"{os.getpid()} {boot} {ticks}\n")
                self.assertIn("ON_IPV4",call("status"))
                (run/"owner").write_text("corrupt\n")
                self.assertEqual(call("status"),"ERROR: invalid worker state")
                (run/"owner").write_text(f"{os.getpid()} {boot} 0\n")
                self.assertEqual(call("status"),"ERROR: worker stopped; inspect routes before restart")
                self.assertIn("TRAFFIC_ERROR",call("snapshot"))
                (run/"owner").unlink()
            (stats/"rx_bytes").write_text("bad\n")
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
            (stats/"rx_bytes").unlink()
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
            (run/"stop").touch()
            self.assertEqual(call("status"),"STOP_REQUESTED")
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
            (run/"stop").unlink()
            (run/"pid").write_text("bad\n")
            self.assertEqual(call("status"),"ERROR: invalid worker state")
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
            (run/"pid").unlink()
            self.assertIn("ERROR:",call("status"))
            self.assertIn("TRAFFIC_ERROR",call("snapshot"))
            (run/"state").unlink()
            self.assertEqual(call("status"),"STARTING")
            import time
            os.utime(run,(time.time()-60,time.time()-60))
            self.assertIn("ERROR:",call("status"))
            run.rmdir()
            self.assertEqual(call("status"),"OFF")
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
class PerformanceTest(unittest.TestCase):
    def shell(self, script):
        r=subprocess.run(["sh","-eu","-c",script],text=True,capture_output=True,timeout=10)
        self.assertEqual(r.returncode,0,r.stderr)
        return r.stdout.strip()

    def test_parallel_journal(self):
        func=SOURCE.split("journal() (",1)[1].split("\n)",1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            self.shell("BASE="+tmp+"\njournal() ("+func+"\n)\nfor n in $(seq 1 36); do journal EVENT_$n & done; wait")
            lines=(pathlib.Path(tmp)/"events.log").read_text().splitlines()
            self.assertEqual(len(lines),36)
            self.assertEqual({l.split()[-1] for l in lines},{f"EVENT_{i}" for i in range(1,37)})
    def test_proxy_readiness(self):
        func=SOURCE.split("proxy_ready() {",1)[1].split("\n}",1)[0]
        self.assertEqual(self.shell("proxy_ready() {"+func+"\n}\n"+"""
check_stop(){ :; }
kill(){ return 0; }
awk(){ return 0; }
sleep(){ echo unexpected_sleep; return 1; }
proxy_ready 123 4968
echo ready
"""),"ready")
        self.assertEqual(self.shell("proxy_ready() {"+func+"\n}\n"+"""
check_stop(){ :; }
kill(){ return 1; }
if proxy_ready 123 4968; then exit 7; fi
echo dead
"""),"dead")
        self.assertEqual(self.shell("proxy_ready() {"+func+"\n}\n"+"""
check_stop(){ :; }
kill(){ return 0; }
awk(){ return 1; }
sleep(){ echo wait; }
proxy_ready 123 4968
echo ready
"""),"wait\nwait\nready")

    def test_tun_requires_address_and_up(self):
        func=SOURCE.split("tun_ready() {",1)[1].split("\n}",1)[0]
        self.assertEqual(self.shell("tun_ready() {"+func+"\n}\n"+"""
H=123; TUN=novatvtest
check_stop(){ :; }
kill(){ return 0; }
sleep(){ echo unexpected_sleep; return 1; }
ip(){ if [ "$1" = -4 ]; then echo 'inet 198.18.0.1/32 scope global'; else echo '1: novatvtest: <POINTOPOINT,UP,LOWER_UP>'; fi; }
tun_ready
echo ready
"""),"ready")
        self.assertEqual(self.shell("tun_ready() {"+func+"\n}\n"+"""
H=123; TUN=novatvtest
check_stop(){ :; }
kill(){ return 0; }
sleep(){ echo wait; }
ip(){ if [ "$1" = -4 ]; then echo 'inet 198.18.0.1/32 scope global'; else echo '1: novatvtest: <POINTOPOINT,LOWER_UP>'; fi; }
if tun_ready; then exit 7; fi
echo not_ready
"""),"wait\nwait\nwait\nnot_ready")

    def test_hev_profile(self):
        func=SOURCE.split("hev_profile() {",1)[1].split("\n# ",1)[0].split("\n}\n",1)[0]
        writer=SOURCE.split("write_hev() {",1)[1].split("\n}",1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)
            (p/"mtu").write_text("1420\n")
            func=func.replace('/sys/class/net/$IFACE/mtu',str(p/"mtu"))
            shell="hev_profile() {"+func+"\n}\nwrite_hev() {"+writer+"\n}\n"
            shell+="BASE="+str(p)+"; IFACE=eth0\noptional_memory_ok(){ return 1; }\nhev_profile\nwrite_hev\n"
            self.shell(shell)
            cfg=(p/"hev.yml").read_text()
            self.assertIn("mtu: 1420",cfg)
            self.assertIn("tcp-buffer-size: 32768",cfg)
            self.assertIn("udp-recv-buffer-size: 262144",cfg)
            (p/"mtu").write_text("1500\n")
            self.shell(shell.replace("return 1","return 0"))
            cfg=(p/"hev.yml").read_text()
            self.assertIn("mtu: 1500",cfg)
            self.assertNotIn("tcp-buffer-size",cfg)


    def test_independent_monitor_fallback(self):
        func=SOURCE.split("monitor_info() {",1)[1].split("uptime_s() {",1)[0]
        body="monitor_info() {"+func+"""
BASE=mock
geo_json(){ python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["ip"],d["country"])'; }

SLOT=UA; WANT=UA; ENTRY=203.0.113.9; PUB=203.0.113.8; LOC=UA; TUN=novatvtest; PEER=192.0.2.1; IFACE=eth0; NET='192.0.2.254 eth0'; PRIMARY=unavailable; DIRECT=203.0.113.8; SOCKS=203.0.113.8; COUNTRY=UA; ROUTE=ok
check_stop(){ :; }
journal(){ :; }
network_path(){ printf '%s\\n' "$NET"; }
ip(){ [ "$ROUTE" = ok ] || return 1; if [ "$3" = 1.1.1.1 ]; then echo "dev $TUN"; else echo "dev $IFACE"; fi; }
prove(){ PROOF_UNAVAILABLE=0; case "$PRIMARY" in ok) return 0;; mismatch) return 1;; *) PROOF_UNAVAILABLE=1;return 1;; esac; }
curl(){
 case "$*" in *--socks5-hostname*) x="$SOCKS";; *) x="$DIRECT";; esac
 [ "$x" != fail ] || return 1
 printf '{\\n  "ip": "%s",\\n  "country": "%s"\\n}\\n' "$x" "$COUNTRY"
}
monitor_prove
[ "$MONITOR_SOURCE" = fallback ]
PRIMARY=mismatch
if monitor_prove; then exit 7; fi
PRIMARY=unavailable; DIRECT=203.0.113.7
if monitor_prove; then exit 8; fi
DIRECT=203.0.113.8; SOCKS=203.0.113.7
if monitor_prove; then exit 9; fi
SOCKS=203.0.113.8; COUNTRY=MX
if monitor_prove; then exit 10; fi
COUNTRY=UA; ROUTE=bad
if monitor_prove; then exit 11; fi
ROUTE=ok; SLOT=00
monitor_prove
PRIMARY=ok; DIRECT=fail; SOCKS=fail
monitor_prove
[ "$MONITOR_SOURCE" = primary ]
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

if __name__=="__main__": unittest.main()
