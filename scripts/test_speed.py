"""Offline test of concurrent HTTPS measurement, without real network."""
import pathlib
import shlex
import subprocess
import tempfile
import unittest

SOURCE=pathlib.Path("controller.sh").read_text()
CASE=SOURCE.split("\nspeed)\n",1)[1].split("\ntraffic)\n",1)[0]

class SpeedTest(unittest.TestCase):
    def check(self, scenario, expected, mode="full"):
        with tempfile.TemporaryDirectory() as d:
            root=pathlib.Path(d)
            (root/"healthy-since").write_text("123\n")
            state=root/"status.sh"
            state.write_text("""#!/bin/sh
if [ "$TEST_MODE" = offline ]; then echo OFF
elif [ "$TEST_MODE" = changed ] && [ -f "$RUN/changed" ]; then echo 'ON_IPV4 U33 UA KBP 203.0.113.2 UA 0123456789'
else echo 'ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789'
fi
""")
            if scenario=="busy": (root/".speed-lock").mkdir()
            script="RUN="+shlex.quote(d)+"\nBASE="+shlex.quote(d)+"\nSELF="+shlex.quote(str(state))+"\nTEST_MODE="+shlex.quote(scenario)+"\nexport RUN TEST_MODE\n"
            script+="""
awk(){
  case "$*" in
    *'/proc/uptime'*) if [ -f "$RUN/clock" ]; then echo 1200; else touch "$RUN/clock"; echo 1000; fi;;
    *) command awk "$@";;
  esac
}
curl(){
  case "$*" in *'--socks5-hostname 127.0.0.1:18792'*) ;; *) return 99;; esac
  case "$*" in *'bytes=2500000') n=2500000; expected=2;; *'bytes=5000000') n=5000000; expected=4;; *) return 98;; esac
  # Each process must see all other streams before it can return.
  mktemp "$RUN/started.XXXXXX" >/dev/null
  k=0
  while [ "$(find "$RUN" -name 'started.*' | wc -l)" -lt "$expected" ]; do
    k=$((k+1)); [ "$k" -lt 100 ] || return 97
    sleep 0.02
  done
  case "$TEST_MODE" in
    timeout) return 28;;
    changed) touch "$RUN/changed";;
    cancel) touch "$BASE/.speed-lock/cancel";;
    short) printf '200 100 2.0\\n'; return 0;;
  esac
  printf '200 %s 2.0\\n' "$n"
}
case speed in
speed)
"""+CASE+"\nesac\n"
            r=subprocess.run(["sh","-eu","-c",script,"sh","speed",mode],capture_output=True,text=True,timeout=10)
            self.assertEqual(r.returncode,0,r.stderr)
            self.assertEqual(r.stdout.strip(),expected)
            self.assertEqual((root/".speed-lock").exists(),scenario=="busy")
    def test_four_parallel(self): self.check("ok","SPEED|0123456789|800|4|20")
    def test_two_parallel(self): self.check("ok","SPEED|0123456789|200|2|5","quick")
    def test_offline(self): self.check("offline","SPEED_ERROR: VPN is not verified")
    def test_changed(self): self.check("changed","SPEED_ERROR: connection changed")
    def test_cancel(self): self.check("cancel","SPEED_ERROR: cancelled")
    def test_timeout(self): self.check("timeout","SPEED_ERROR: download incomplete or timed out")
    def test_short(self): self.check("short","SPEED_ERROR: invalid response")
    def test_busy(self): self.check("busy","SPEED_ERROR: another measurement is active")
    def test_mode(self): self.check("ok","SPEED_ERROR: invalid mode","bad")
if __name__=="__main__": unittest.main()
