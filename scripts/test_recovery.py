"""Offline shell regression checks. No root, real routes, or network access."""
import pathlib
import subprocess
import tempfile
import unittest

SOURCE = pathlib.Path("controller.sh").read_text()
PROVE = SOURCE.split("\nprove() {", 1)[1].split("\nuptime_s()", 1)[0]
SUPERVISOR = SOURCE.split("\nsupervisor)\n", 1)[1].split("\nworker)\n", 1)[0]

class RecoveryTest(unittest.TestCase):
    def proof(self, global_ip, proxy_ip, country="UA", entry="104.28.1.1", expected=True):
        script = """
        SLOT=UA; WANT=UA; ENTRY=104.28.1.1; EXIT_IP=203.0.113.1
        TRACE=https://example.invalid/
        curl() {
          case "$*" in
            *127.0.0.1:1819*) printf 'ip=%s\\nwarp=on\\n' "$FRESH_ENTRY";;
            *127.0.0.1:18792*) printf 'ip=%s\\nloc=UA\\n' "$PROXY_IP";;
            *) printf 'ip=%s\\nloc=%s\\ncolo=KBP\\n' "$GLOBAL_IP" "$COUNTRY";;
          esac
        }
        prove() {""" + PROVE + """
        if prove; then printf '%s %s\\n' "$PUB" "$LOC"; else exit 7; fi
        """
        import os
        env = dict(os.environ, GLOBAL_IP=global_ip, PROXY_IP=proxy_ip,
                   COUNTRY=country, FRESH_ENTRY=entry)
        r = subprocess.run(["sh", "-eu", "-c", script], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0 if expected else 7, r.stderr)
        if expected:
            self.assertEqual(r.stdout.strip(), global_ip+" "+country)

    def test_exit_rotation(self):
        self.proof("203.0.113.2", "203.0.113.2")
        self.proof("203.0.113.2", "203.0.113.3", expected=False)
        self.proof("203.0.113.2", "203.0.113.2", country="RU", expected=False)
        self.proof("203.0.113.2", "203.0.113.2", entry="203.0.113.2", expected=False)
        self.proof("203.0.113.1", "203.0.113.1")
        self.proof("104.28.1.1", "104.28.1.1", expected=False)

    def supervisor(self, mode, count, final):
        with tempfile.TemporaryDirectory() as d:
            base = pathlib.Path(d)
            (base/"run").mkdir()
            if mode=="manual": (base/"run"/"pin").write_text("0123456789\n")
            (base/"child.sh").write_text("""
                [ "$1" = worker ] && [ "$2" = 0 ] && [ "$3" = UA ] && [ "$4" = supervised ] || exit 99
                if [ "$MODE" = manual ]; then [ "$(cat "$BASE/run/pin")" = 0123456789 ] || exit 99; fi
                N=0; if [ -f "$BASE/count" ]; then read -r N < "$BASE/count"; fi
                N=$((N+1)); echo "$N" > "$BASE/count"
                case "$MODE" in
                  fatal) echo 'ERROR: route cleanup failed' > "$BASE/run/session-result";;
                  crash) exit 99;;
                  success) if [ "$N" = 2 ]; then echo OFF > "$BASE/run/session-result"; else echo 'RETRY: connection lost' > "$BASE/run/session-result"; fi;;
                  *) echo 'RETRY: connection lost' > "$BASE/run/session-result";;
                esac
            """)
            script = """
            export BASE MODE
            RUN="$BASE/run"; SELF="$BASE/child.sh"
            valid_slot() { [ "$1" = UA ]; }
            say() { printf '%s\\n' "$*" > "$RUN/state"; }
            sleep() { if [ "$MODE" = stop ]; then touch "$RUN/stop"; fi; }
            case "$1" in
            supervisor)
            """ + SUPERVISOR + """
            esac
            """
            import os
            r = subprocess.run(["sh", "-u", "-c", script, "test", "supervisor", "UA"],
                               env=dict(os.environ, BASE=d, MODE=mode), timeout=10,
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual((base/"count").read_text().strip(), str(count))
            self.assertEqual((base/"last-state").read_text().strip(), final)
            self.assertFalse((base/"run").exists())

    def test_bounded_retries(self):
        self.supervisor("retry", 4, "ERROR: automatic reconnect exhausted")

    def test_manual_retries_keep_pin(self):
        self.supervisor("manual", 4, "ERROR: selected server unavailable; choose another or automatic")

    def test_stop_during_backoff(self):
        self.supervisor("stop", 1, "OFF")

    def test_no_retry_on_cleanup_error(self):
        self.supervisor("fatal", 1, "ERROR: route cleanup failed")

    def test_no_retry_on_worker_crash(self):
        self.supervisor("crash", 1, "ERROR: worker ended without cleanup; inspect routes")

    def test_successful_recovery(self):
        self.supervisor("success", 2, "OFF")

if __name__ == "__main__":
    unittest.main()
