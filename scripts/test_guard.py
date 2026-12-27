"""Offline route-guard regression checks; never touches a real routing table."""
from pathlib import Path
import tempfile, subprocess, unittest, os
SRC=Path("controller.sh").read_text()
FUNCS=SRC.split("# Optional protection during connection/recovery.",1)[1].split("route_report() {",1)[0]
FUNCS=FUNCS[FUNCS.index("guard_add() {"):]
MOCK=r'''
ip() {
 key=$(printf '%s_%s' "$1" "$4" | tr '/:' '__')
 case "$3" in
 show) key=$(printf '%s_%s' "$1" "$5" | tr '/:' '__'); [ ! -f "$MOCK/$key" ] || cat "$MOCK/$key";;
 add) key=$(printf '%s_%s' "$1" "$5" | tr '/:' '__'); [ "$FAIL" != "$5" ] || return 1; [ ! -f "$MOCK/$key" ] || return 1; printf 'blackhole %s proto 242 metric 32765\n' "$5" > "$MOCK/$key";;
 del) key=$(printf '%s_%s' "$1" "$5" | tr '/:' '__'); [ -f "$MOCK/$key" ] || return 1; grep -Fxq "blackhole $5 proto 242 metric 32765" "$MOCK/$key" || return 1; rm "$MOCK/$key";;
 *) return 99;;
 esac
}
'''
class GuardTests(unittest.TestCase):
 def run_case(self, fail="", foreign=False):
  with tempfile.TemporaryDirectory() as d:
   root=Path(d); run=root/'run'; run.mkdir(); mock=root/'ip';mock.mkdir()
   (run/'guard-request').touch()
   if foreign:(mock/'-4_0.0.0.0_1').write_text('0.0.0.0/1 dev eth0\n')
   body=MOCK+FUNCS+r'''
if guard_install; then
  echo INSTALLED
  [ -f "$RUN/guard-v4a" ] && [ -f "$RUN/guard-v6b" ] || exit 5
else echo REFUSED; fi
guard_cleanup || exit 6
[ ! -f "$RUN/guard-request" ] || exit 7
'''
   result=subprocess.run(['sh','-eu','-c',body],env=dict(os.environ,RUN=str(run),MOCK=str(mock),FAIL=fail),capture_output=True,text=True)
   self.assertEqual(result.returncode,0,result.stderr)
   self.assertEqual(result.stdout.strip(),"REFUSED" if fail or foreign else "INSTALLED")
   self.assertEqual(list(run.iterdir()),[])
   self.assertEqual(len(list(mock.iterdir())),1 if foreign else 0)
   if foreign:self.assertEqual((mock/'-4_0.0.0.0_1').read_text(),'0.0.0.0/1 dev eth0\n')
 def test_healthy(self):self.run_case()
 def test_partial_rollback(self):self.run_case(fail="::/1")
 def test_foreign_never_deleted(self):self.run_case(foreign=True)
if __name__=="__main__":unittest.main()
