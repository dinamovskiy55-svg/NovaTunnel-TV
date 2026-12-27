"""Offline test of manual HTTPS latency and upload; no real network."""
import pathlib
import shlex
import subprocess
import tempfile
import unittest

SOURCE=pathlib.Path("controller.sh").read_text()
CASE=SOURCE.split("\nnet-test)\n",1)[1].split("\nspeed)\n",1)[0]

class NetworkTest(unittest.TestCase):
    def check(self, scenario, mode, expected):
        with tempfile.TemporaryDirectory() as d:
            root=pathlib.Path(d)
            (root/"healthy-since").write_text("123\n")
            state=root/"status.sh"
            state.write_text("""#!/bin/sh
if [ "$TEST_MODE" = offline ]; then echo OFF
elif [ -f "$RUN/changed" ]; then echo 'ON_IPV4 U33 UA KBP 203.0.113.2 UA 0123456789'
else echo 'ON_IPV4 U32 UA KBP 203.0.113.1 UA 0123456789'
fi
""")
            if scenario=="busy": (root/".speed-lock").mkdir()
            script="RUN="+shlex.quote(d)+"\nBASE="+shlex.quote(d)+"\nSELF="+shlex.quote(str(state))+"\nTEST_MODE="+shlex.quote(scenario)+"\nexport RUN TEST_MODE\n"
            script+="""
curl(){
  case "$*" in *'--socks5-hostname 127.0.0.1:18792'*) ;; *) return 99;; esac
  case "$*" in *'--proto =https'*) ;; *) return 99;; esac
  if [ "$TEST_MODE" = changed ]; then touch "$RUN/changed"; fi
  if [ "$TEST_MODE" = stop ]; then touch "$RUN/stop"; fi
  if [ "$TEST_MODE" = cancel ]; then touch "$BASE/.speed-lock/cancel"; fi
  case "$*" in
   *'__down?bytes=1')
     n=0; if [ -f "$RUN/attempt" ]; then read -r n < "$RUN/attempt"; fi
     n=$((n+1)); echo "$n" > "$RUN/attempt"
     if [ "$TEST_MODE" = timeout ]; then return 28; fi
     if [ "$TEST_MODE" = partial ] && [ "$n" = 2 ]; then return 28; fi
     if [ "$TEST_MODE" = short ]; then printf '200 0 0.1\\n'; return 0; fi
     printf '200 1 0.%s\\n' "$n"
     ;;
   *'__up?bytes=5000000')
     case "$*" in *'--data-binary @'*) ;; *) return 99;; esac
     payload=$(find "$BASE/.speed-lock" -name payload)
     [ "$(wc -c < "$payload")" -eq 5000000 ] || return 99
     if [ "$TEST_MODE" = timeout ]; then return 28; fi
     if [ "$TEST_MODE" = short ]; then printf '200 100 2.0\\n'; else printf '200 5000000 2.0\\n'; fi
     ;;
   *) return 99;;
  esac
}
case net-test in
net-test)
"""+CASE+"\nesac\n"
            r=subprocess.run(["sh","-eu","-c",script,"sh","net-test",mode],capture_output=True,text=True,timeout=10)
            self.assertEqual(r.returncode,0,r.stderr)
            self.assertEqual(r.stdout.strip(),expected)
            self.assertEqual((root/".speed-lock").exists(),scenario=="busy")
    def test_latency(self): self.check("ok","latency","LATENCY|200|100|300|3")
    def test_partial(self): self.check("partial","latency","LATENCY|200|100|300|2")
    def test_no_response(self): self.check("timeout","latency","NET_TEST_ERROR: no HTTPS response")
    def test_upload(self): self.check("ok","upload","UPLOAD|200|5")
    def test_upload_short(self): self.check("short","upload","NET_TEST_ERROR: upload incomplete or timed out")
    def test_upload_timeout(self): self.check("timeout","upload","NET_TEST_ERROR: upload incomplete or timed out")
    def test_changed(self): self.check("changed","latency","NET_TEST_ERROR: connection changed")
    def test_cancel(self): self.check("cancel","upload","NET_TEST_ERROR: cancelled")
    def test_stop(self): self.check("stop","upload","NET_TEST_ERROR: connection changed")
    def test_offline(self): self.check("offline","latency","NET_TEST_ERROR: VPN is not verified")
    def test_busy(self): self.check("busy","upload","NET_TEST_ERROR: measurement already active")
    def test_invalid_mode(self): self.check("ok","anything","NET_TEST_ERROR: invalid mode")
if __name__=="__main__": unittest.main()
