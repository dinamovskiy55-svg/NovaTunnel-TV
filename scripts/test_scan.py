"""Offline test of scan classification and HTTPS response validation.
No network, root or real route changes.
"""
import pathlib
import subprocess
import unittest

SOURCE = pathlib.Path("controller.sh").read_text()
TRACE_IP = "trace_ip() {"+SOURCE.split("trace_ip() {",1)[1].split("\n}",1)[0]+"\n}\n"
FUNCTIONS = SOURCE.split("  fetch_probe() {", 1)[1].split("  # With no TUN", 1)[0]
CLASSIFY = SOURCE.split("  classify_scan() {",1)[1].split('  # Freeze the candidate order',1)[0]

class ScanTest(unittest.TestCase):
    def shell(self, body):
        r=subprocess.run(["sh","-eu","-c",TRACE_IP+body], capture_output=True,text=True,timeout=10)
        self.assertEqual(r.returncode,0,r.stderr)
        return r.stdout.strip()

    def classify(self, hits, tries, good, local, before, after, times=""):
        body=f' HITS={hits}; TRIES={tries}; GOOD_ROUNDS={good}; LOCAL_ERROR={local}; BEFORE={before}; AFTER={after}; TIMES="{times}"\n'
        return self.shell(body+"classify_scan() {"+CLASSIFY+'\nclassify_scan\nprintf "%s %s\\n" "$RESULT" "$MS"')

    def test_confirmed(self):
        self.assertEqual(self.classify(3,3,1,0,0,0,"20 40 60"),"OK 40")
        self.assertEqual(self.classify(6,6,2,0,1,1,"10 30 100 200 500 900"),"OK 150")
        self.assertEqual(self.classify(4,6,2,0,1,0,"10 100 300 500"),"PARTIAL 200")
        self.assertEqual(self.classify(5,6,1,0,1,1,"10 20 30 40 50"),"OK 30")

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
if trace_fields 'ip=999.0.113.1
loc=UA'; then exit 10; fi
if trace_fields 'ip=203.0.113.1
ip=203.0.113.2
loc=UA'; then exit 11; fi
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

    def test_independent_web_fallback(self):
        body = 'fetch_probe() {'+FUNCTIONS+"""
GOOGLE=google; MOZILLA=mozilla; MICROSOFT=microsoft
check_stop(){ :; }
fetch_probe(){
 case "$2" in
 google) [ "$G_OK" = 1 ] || return 1; printf '\\n204 0.100\\n';;
 mozilla) [ "$M_OK" = 1 ] || return 1; printf 'success\\n\\n200 0.200\\n';;
 microsoft) [ "$MS_OK" = 1 ] || return 1; printf 'Microsoft Connect Test\\n\\n200 0.300\\n';;
 esac
}
G_OK=1; M_OK=1; MS_OK=1
web_probes 18792
[ "$WEB_COUNT" = 2 ] && [ "$WEB_TIMES" = ' 100 200' ]
G_OK=0; M_OK=1
web_probes 18792
[ "$WEB_COUNT" = 2 ] && [ "$WEB_TIMES" = ' 200 300' ]
G_OK=0; M_OK=0
web_probes 18792
[ "$WEB_COUNT" = 1 ] && [ "$WEB_TIMES" = ' 300' ]
MS_OK=0
web_probes 18792
[ "$WEB_COUNT" = 0 ]
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

    def test_conflicting_country(self):
        body='LOCAL_ERROR=0; GEO_MISMATCH=1; SAME_IP=0; GOOD_ROUNDS=2; HITS=6; TRIES=6; BEFORE=0; AFTER=0; TIMES="10 10 10 10 10 10"\n'
        self.assertEqual(self.shell(body+"classify_scan() {"+CLASSIFY+'\nclassify_scan\necho "$RESULT"'),"PARTIAL")

    def test_regional_measurement(self):
        func=SOURCE.split("  region_target() {",1)[1].split("  # Optional independent source.",1)[0]
        body="region_target() {"+func+"""
WANT=UA; RATE=0; REGION_MS=0; RATE_SCOPE=NONE
curl(){ printf '%s\\n' "$PAYLOAD"; return "$MOCK_RC"; }
PAYLOAD='206 4194304 0.200 1.200'; MOCK_RC=0
measure_region_speed
[ "$RATE_SCOPE" = REGIONAL ] && [ "$RATE" = 336 ] && [ "$REGION_MS" = 200 ]
PAYLOAD='200 4194304 0.200 1.200'
if measure_region_speed; then exit 7; fi
WANT=DE
measure_region_speed
WANT=ZZ
if measure_region_speed; then exit 8; fi
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

    def test_scan_download_measurement(self):
        func=SOURCE.split("  measure_scan_speed() {",1)[1].split("  # Country-aware",1)[0]
        body="measure_scan_speed() {"+func+"""
curl(){ printf '%s\\n' "$PAYLOAD"; return "$MOCK_RC"; }
MOCK_RC=0
PAYLOAD='200 10000000 0.500 1.500'
measure_scan_speed
[ "$RATE" = 800 ]
MOCK_RC=28
PAYLOAD='200 3000000 1.000 4.000'
measure_scan_speed
[ "$RATE" = 80 ]
PAYLOAD='200 1000 1.000 4.000'
if measure_scan_speed; then exit 7; fi
PAYLOAD='302 3000000 1.000 4.000'
if measure_scan_speed; then exit 8; fi
PAYLOAD='200 3000000 3.950 4.000'
if measure_scan_speed; then exit 9; fi
MOCK_RC=0
PAYLOAD='200 9999999 0.500 1.500'
if measure_scan_speed; then exit 10; fi
MOCK_RC=18
PAYLOAD='200 10000000 0.500 1.500'
if measure_scan_speed; then exit 11; fi
echo OK
"""
        self.assertEqual(self.shell(body),"OK")

if __name__=="__main__":
    unittest.main()
