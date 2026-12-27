"""Offline test of embedded Stop against legacy controller, no real routes."""
import pathlib
import subprocess
import tempfile
import unittest
import os
import shlex

SOURCE=pathlib.Path("scripts/setup_probe.sh").read_text()
class StaleTest(unittest.TestCase):
    def run_case(self, mode, action="stop"):
        with tempfile.TemporaryDirectory() as d:
            root=pathlib.Path(d)
            base=root/"base";base.mkdir(mode=0o700)
            run=base/"run";run.mkdir()
            (run/"pid").write_text("999999\n")
            (run/"state").write_text("ON_IPV4 U10 DE FRA 192.0.2.1 00\n")
            if mode in ("missing","missing_empty","missing_route","missing_recent"):
                (run/"pid").unlink()
                if mode=="missing_empty":(run/"state").unlink()
            if mode=="upgrade":(run/"state").write_text("UPGRADING\n")
            if mode=="transaction":
                (run/"state").write_text("UPGRADING\n");(base/".upgrade-transaction").write_text("backup.aaaaaa .upgrade.bbbbbb\n")
            if mode=="pretransaction":
                (run/"state").write_text("UPGRADING\n");(run/"upgrade-managed").write_text("NOVA_JOURNAL_V1\n")
            (base/"aether-masque.toml").write_text("identity")
            (base/"personal.json").write_text("personal")
            (base/"countries.json").write_text("catalog")
            (base/"last-state").write_text("ERROR: stale\n")
            controller=base/"controller.sh"
            controller.write_text("""#!/bin/sh
case "$1" in
 status) if [ "$MODE" = normal ] || [ "$MODE" = reused ]; then echo 'ON_IPV4 U10 DE FRA 192.0.2.1 00'; else echo 'ERROR: worker stopped; inspect routes before restart'; fi;;
 stop) echo STOP_REQUESTED;;
esac
""")
            controller.chmod(0o700)
            proc=root/"proc";proc.mkdir()
            (proc/"stat").write_text("btime 200\n")
            (proc/"1").mkdir();(proc/"1"/"stat").write_text("mock")
            if mode=="reused_sameboot":
                boot="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
                bpath=proc/"sys/kernel/random";bpath.mkdir(parents=True)
                (bpath/"boot_id").write_text(boot+"\n")
                (proc/"999999").mkdir()
                (proc/"999999"/"stat").write_text("999999 (other) S "+"1 "*18+"500 0\n")
                (run/"owner").write_text(f"999999 {boot} 100\n")
            if mode=="core":
                (proc/"22").mkdir();(proc/"22"/"exe").symlink_to(base/"xray")
            if mode=="controller":
                (proc/"22").mkdir();(proc/"22"/"cmdline").write_bytes(b"/bin/sh\0"+str(controller).encode()+b"\0worker\0")
            mocks="""
id(){ echo 0; }
stat(){ case "$2" in '%u:%a') echo 0:700;; %Y) if [ "$MODE" = reused ]; then echo 100; elif [ "$MODE" = missing_recent ]; then date +%s; else echo 300; fi;; *) return 1;; esac; }
kill(){ [ "$MODE" = reused ] || [ "$MODE" = reused_sameboot ] || [ "$MODE" = normal ] || [ "$MODE" = alive ]; }
ip(){
  case "$*" in
    "link show") if [ "$MODE" = tun ]; then echo '3: novatvtest: <UP>'; fi;;
    "-4 route show exact 162.159.198.1/32") if [ "$MODE" = route ] || [ "$MODE" = missing_route ]; then echo '162.159.198.1 via 192.0.2.1 dev eth0'; fi;;
    "-4 route show exact 0.0.0.0/1") [ "$MODE" != ipfail ] || return 1;;
    "-4 route show exact "*) ;;
    *) echo unexpected >&2; return 1;;
  esac
  return 0
}
"""
            shell=SOURCE.replace("/proc/",str(proc)+"/").replace("BASE=/var/lib/novatunnel-tv","BASE="+shlex.quote(str(base))).replace('RUN="$BASE/run"','RUN="$BASE/run"\n'+mocks,1)
            p=subprocess.run(["sh","-c",shell,"sh",action],env=dict(os.environ,MODE=mode),capture_output=True,text=True,timeout=10)
            self.assertEqual(p.returncode,0,p.stderr)
            for name,expected in [("aether-masque.toml","identity"),("personal.json","personal"),("countries.json","catalog")]:
                self.assertEqual((base/name).read_text(),expected)
            recovered=mode in ("dead","reused","reused_sameboot","missing","missing_empty")
            self.assertEqual(run.exists(),not recovered,p.stdout+p.stderr)
            if recovered:
                self.assertEqual(p.stdout.strip(),"POWER_RECOVERED" if action=="status" else "OFF")
                self.assertEqual((base/"last-state").read_text(),"OFF\n")
            elif mode in ("transaction","pretransaction"):
                self.assertEqual(p.stdout.strip(),"UPGRADE_RECOVERY_REQUIRED")
            elif action=="status" and mode=="normal":
                self.assertIn("ON_IPV4",p.stdout)
            elif mode=="normal":
                self.assertEqual(p.stdout.strip(),"STOP_REQUESTED")
            else:
                self.assertTrue(p.stdout.startswith("ERROR:"),p.stdout)
                if not mode.startswith("missing"): self.assertTrue((run/"pid").exists())
                self.assertFalse((run/".recovery").exists())
                self.assertEqual((base/"last-state").read_text(),"ERROR: stale\n")
    def test_missing_pid_stale(self):self.run_case("missing","status")
    def test_empty_stale(self):self.run_case("missing_empty","stop")
    def test_missing_pid_route_refused(self):self.run_case("missing_route","status")
    def test_recent_missing_pid_not_reclaimed(self):self.run_case("missing_recent","status")
    def test_dead_legacy_worker(self):self.run_case("dead")
    def test_reused_pid_after_reboot(self):self.run_case("reused")
    def test_reused_pid_status_not_on(self):self.run_case("reused","status")
    def test_pid_reuse_same_boot(self):self.run_case("reused_sameboot","status")
    def test_interrupted_transaction_status(self):self.run_case("transaction","status")
    def test_interrupted_staging_status(self):self.run_case("pretransaction","status")
    def test_dead_session_auto_recovery(self):self.run_case("dead","status")
    def test_auto_recovery_refuses_uncertain(self):
        for mode in ("alive","route","tun","core","controller","ipfail","upgrade"):
            with self.subTest(mode=mode):self.run_case(mode,"status")
    def test_normal_stop(self):self.run_case("normal")
    def test_refuse_uncertain(self):
        for mode in ("alive","route","tun","core","controller","ipfail","upgrade"):
            with self.subTest(mode=mode):self.run_case(mode)
if __name__=="__main__":unittest.main()
