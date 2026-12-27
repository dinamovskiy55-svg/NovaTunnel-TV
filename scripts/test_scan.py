"""Offline test of scan classification and HTTPS response validation.
No network, root or real route changes.
"""
import pathlib
import subprocess
import unittest

SOURCE = pathlib.Path("controller.sh").read_text()
FUNCTIONS = SOURCE.split("  fetch_probe() {", 1)[1].split("  # With no TUN", 1)[0]
CLASSIFY = SOURCE.split("  classify_scan() {",1)[1].split('  # Freeze the candidate order',1)[0]

class ScanTest(unittest.TestCase):
    def shell(self, body):
        r=subprocess.run(["sh","-eu","-c",body], capture_output=True,text=True,timeout=10)
        self.assertEqual(r.returncode,0,r.stderr)
        return r.stdout.strip()

    def classify(self, hits, tries, good, local, before, after, times=""):
        body=f' HITS={hits}; TRIES={tries}; GOOD_ROUNDS={good}; LOCAL_ERROR={local}; BEFORE={before}; AFTER={after}; TIMES="{times}"\n'
        return self.shell(body+"classify_scan() {"+CLASSIFY+'\nclassify_scan\nprintf "%s %s\\n" "$RESULT" "$MS"')

    def test_confirmed(self):
        self.assertEqual(self.classify(6,6,2,0,1,1,"10 30 100 200 500 900"),"OK 150")
        self.assertEqual(self.classify(4,6,2,0,1,0,"10 100 300 500"),"OK 200")

    def test_uncertain(self):
        self.assertEqual(self.classify(2,6,1,0,1,1,"50 150"),"PARTIAL 100")
        self.assertEqual(self.classify(0,6,0,0,1,0),"PARTIAL 0")
        self.assertEqual(self.classify(0,3,0,1,1,1),"PARTIAL 0")
        self.assertEqual(self.classify(6,6,0,0,1,1,"100 100 100 100 100 100"),"PARTIAL 100")

    def test_confirmed_unavailable(self):
        self.assertEqual(self.classify(0,6,0,0,1,1),"FAIL 0")

    def test_endpoint_validation(self):
        body = 'fetch_probe() {'+FUNCTIONS+"""
GOOGLE=google; MOZILLA=mozilla
fetch_probe() { printf '%s\\n' "$PAYLOAD"; }
PAYLOAD='
204 0.123'
google_probe 18792
[ "$LATENCY" = 123 ]
PAYLOAD='login page
200 0.123'
if google_probe 18792; then exit 7; fi
if mozilla_probe 18792; then exit 8; fi
PAYLOAD='success

200 0.250'
mozilla_probe 18792
[ "$LATENCY" = 250 ]
PAYLOAD='success
302 0.001'
if mozilla_probe 18792; then exit 9; fi
trace_fields 'ip=203.0.113.1
loc=UA'
[ "$PROBE_IP" = 203.0.113.1 ] && [ "$PROBE_LOC" = UA ]
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

    def test_scan_download_measurement(self):
        func=SOURCE.split("  measure_scan_speed() {",1)[1].split("  # Two independent Xray starts",1)[0]
        body="measure_scan_speed() {"+func+"""
curl(){ printf '%s\\n' "$PAYLOAD"; }
PAYLOAD='200 5000000 0.500'
measure_scan_speed
[ "$RATE" = 800 ]
PAYLOAD='200 4999999 0.500'
if measure_scan_speed; then exit 7; fi
PAYLOAD='302 5000000 0.500'
if measure_scan_speed; then exit 8; fi
PAYLOAD='200 5000000 0'
if measure_scan_speed; then exit 9; fi
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

if __name__=="__main__":
    unittest.main()
