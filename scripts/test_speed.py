"""Offline test of the actual speed command: never accesses real network."""
import pathlib
import shlex
import subprocess
import tempfile
import unittest

SOURCE=pathlib.Path("controller.sh").read_text()
CASE=SOURCE.split("\nspeed)\n",1)[1].split("\ntraffic)\n",1)[0]

class SpeedTest(unittest.TestCase):
    def check(self, mode, expected):
        with tempfile.TemporaryDirectory() as d:
            root=pathlib.Path(d)
            (root/"healthy-since").write_text("123\n")
            state=root/"status.sh"
            state.write_text("""#!/bin/sh
if [ "$MODE" = offline ]; then echo OFF
elif [ "$MODE" = changed ] && [ -f "$RUN/changed" ]; then echo 'ON_IPV4 U33 UA KBP 203.0.113.2 UA 0123456789'
else echo 'ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789'
fi
""")
            script="RUN="+shlex.quote(d)+"\nSELF="+shlex.quote(str(state))+"\nMODE="+shlex.quote(mode)+"\nexport RUN MODE\n"
            script+="""
curl(){
  case "$*" in *'--socks5-hostname 127.0.0.1:18792'*) ;; *) return 99;; esac
  case "$MODE" in
    timeout) return 28;;
    changed) touch "$RUN/changed";;
    short) printf '200 100 2.0'; return 0;;
  esac
  printf '200 5000000 2.0'
}
case speed in
speed)
"""+CASE+"\nesac\n"
            r=subprocess.run(["sh","-eu","-c",script],capture_output=True,text=True,timeout=10)
            self.assertEqual(r.returncode,0,r.stderr)
            self.assertEqual(r.stdout.strip(),expected)
    def test_valid(self): self.check("ok","SPEED|0123456789|200")
    def test_offline(self): self.check("offline","SPEED_ERROR: VPN is not verified")
    def test_changed(self): self.check("changed","SPEED_ERROR: connection changed")
    def test_timeout(self): self.check("timeout","SPEED_ERROR: download incomplete or timed out")
    def test_short(self): self.check("short","SPEED_ERROR: invalid response")
if __name__=="__main__": unittest.main()
