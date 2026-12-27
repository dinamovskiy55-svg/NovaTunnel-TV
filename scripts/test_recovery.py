"""Offline shell regression checks. No root, real routes, or network access."""
import pathlib
import subprocess
import tempfile
import unittest

SOURCE = pathlib.Path("controller.sh").read_text()
TRACE_IP = "trace_ip() {"+SOURCE.split("trace_ip() {",1)[1].split("\n}",1)[0]+"\n}\n"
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
        r = subprocess.run(["sh", "-eu", "-c", TRACE_IP+script], env=env, capture_output=True, text=True)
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
            journal() { :; }
            compact_journal() { :; }
            local_link_state() { if [ "$MODE" = linkdown ]; then echo DOWN; else echo READY; fi; }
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

    def test_link_down_bounded_wait(self):
        self.supervisor("linkdown", 1, "ERROR: local network unavailable")

    def test_manual_retries_keep_pin(self):
        self.supervisor("manual", 4, "ERROR: selected server unavailable; choose another")

    def test_stop_during_backoff(self):
        self.supervisor("stop", 1, "OFF")

    def test_no_retry_on_cleanup_error(self):
        self.supervisor("fatal", 1, "ERROR: route cleanup failed")

    def test_no_retry_on_worker_crash(self):
        self.supervisor("crash", 1, "ERROR: worker ended without cleanup; inspect routes")

    def test_successful_recovery(self):
        self.supervisor("success", 2, "OFF")

class EntryFallbackTest(unittest.TestCase):
    def run_entry(self, proof, cleanup_fail=False, remembered=None):
        import os
        entry = SOURCE.split("\nopen_entry() {", 1)[1].split("\ncap_logs()", 1)[0]
        with tempfile.TemporaryDirectory() as d:
            base = pathlib.Path(d)
            (base/"aether").write_text("#!/bin/sh\nexit 0\n")
            (base/"aether").chmod(0o700)
            if remembered: (base/"entry-last").write_text(remembered+"\n")
            shell = """
            BASE="$PWD"; RUN="$BASE"; PEER=162.159.198.2; ALT_PEER=162.159.198.1
            GW=192.0.2.1; IFACE=eth0; TRACE=https://example.invalid; P=""; A=""
            check_stop() { :; }
            say() { printf '%s\\n' "$*" > "$BASE/stage"; }
            journal() { printf '%s\\n' "$*" >> "$BASE/events"; }
            die() { echo "$*"; exit 9; }
            kill() { return 0; }
            wait() { return 0; }
            sleep() { :; }
            ip() {
              case "$*" in
                "-4 route show exact "*) [ ! -f "$BASE/route" ] || cat "$BASE/route";;
                "route add "*) [ ! -f "$BASE/route" ] || return 1; printf '%s\\n' "$*" > "$BASE/route";;
                *) return 1;;
              esac
              return 0
            }
            remove_route() {
              [ "$CLEANUP_FAIL" != 1 ] || return 1
              rm -f "$BASE/route"
            }
            curl() {
              read -r _ n _ < "$BASE/stage"
              if [ "$n" = "$PROOF" ]; then printf 'warp=on\\nip=203.0.113.1\\n'; else return 1; fi
            }
            open_entry() {""" + entry + """
            if open_entry; then printf '%s %s\\n' "$PEER" "$PORT"; else exit 7; fi
            """
            r = subprocess.run(["sh", "-u", "-c", TRACE_IP+shell], cwd=d, capture_output=True,
                text=True, timeout=10, env=dict(os.environ, PROOF=str(proof),
                CLEANUP_FAIL=str(int(cleanup_fail))))
            events=(base/"events").read_text()
            return r, events, (base/"route").exists()

    def test_remembered_gateway(self):
        r, events, route = self.run_entry(1, remembered="162.159.198.1 443")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "162.159.198.1 443")
        self.assertTrue(route)
        self.assertEqual(events.count("ENTRY_TRY"), 1)

    def test_invalid_remembered_gateway(self):
        r, events, route = self.run_entry(1, remembered="192.0.2.9 443")
        self.assertEqual(r.stdout.strip(), "162.159.198.2 500")

    def test_primary(self):
        r, events, route = self.run_entry(1)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "162.159.198.2 500")
        self.assertTrue(route)
        self.assertEqual(events.count("ENTRY_TRY"), 1)

    def test_alternate_port(self):
        r, events, route = self.run_entry(2)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "162.159.198.2 443")
        self.assertTrue(route)
        self.assertEqual(events.count("ENTRY_TRY"), 2)

    def test_alternate_gateway(self):
        r, events, route = self.run_entry(4)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "162.159.198.1 500")
        self.assertTrue(route)
        self.assertEqual(events.count("ENTRY_TRY"), 4)

    def test_all_fail_cleanup(self):
        r, events, route = self.run_entry(0)
        self.assertEqual(r.returncode, 7, r.stderr)
        self.assertFalse(route)
        self.assertEqual(events.count("ENTRY_TRY"), 6)

    def test_cleanup_failure_stops_fallback(self):
        r, events, route = self.run_entry(0, cleanup_fail=True)
        self.assertEqual(r.returncode, 9, r.stderr)
        self.assertTrue(route)
        self.assertEqual(events.count("ENTRY_TRY"), 3)
        self.assertNotIn("162.159.198.1", events)

class SelectiveRecoveryTest(unittest.TestCase):
    def run_switch(self, mode):
        import os
        fn = SOURCE.split("\nswitch_exit() {", 1)[1].split("\nprove ||", 1)[0]
        with tempfile.TemporaryDirectory() as d:
            base=pathlib.Path(d)
            if mode=="pin": (base/"pin").touch()
            shell = """
            RUN="$PWD"; SLOT=UA; ID=old; SUPERVISED=1
            SWITCH_COUNT=0; SWITCH_WINDOW=100; A=111; H=222; X=333
            TUN=tun0; IFACE=eth0; PEER=192.0.2.1; TRACE=https://example.invalid
            [ "$MODE" != budget ] || SWITCH_COUNT=2
            [ "$MODE" != unsupervised ] || SUPERVISED=0
            say() { printf '%s\\n' "$*" >> "$RUN/events"; }
            journal() { say "$*"; }
            check_stop() { :; }
            stop_standby() { :; }
            uptime_s() { echo 120; }
            ip() { case "$*" in *1.1.1.1) echo 'dev tun0';; *) echo 'dev eth0';; esac; }
            kill() { if [ "$1" = -0 ]; then return 0; fi; say "kill $1"; }
            wait() { return 0; }
            curl() { [ "$MODE" != entryfail ] || return 1; printf 'warp=on\\nip=192.0.2.9\\n'; }
            avoid_candidate() { say "avoid $ID"; }
            select_exit() { say "select [$1] $2"; [ "$MODE" != selectfail ]; }
            prove() { [ "$MODE" != prooffail ]; }
            record_exit() { say recorded; }
            switch_exit() {""" + fn + """
            if switch_exit; then echo OK; else exit 7; fi
            """
            r=subprocess.run(["sh","-u","-c",TRACE_IP+shell],cwd=d,env=dict(os.environ,MODE=mode),
                text=True,capture_output=True,timeout=10)
            events=(base/"events").read_text() if (base/"events").exists() else ""
            return r,events,(base/"healthy-since").exists()

    def test_selective_success(self):
        r,events,healthy=self.run_switch("ok")
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertIn("kill 333",events)
        self.assertNotIn("kill 111",events)
        self.assertNotIn("kill 222",events)
        self.assertIn("select [old] 3",events)
        self.assertTrue(healthy)

    def test_pin_stays_pinned(self):
        r,events,healthy=self.run_switch("pin")
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertIn("select [] 3",events)
        self.assertNotIn("avoid",events)
        self.assertTrue(healthy)

    def test_failed_entry_or_budget_keeps_old_process(self):
        for mode in ("entryfail","budget","unsupervised"):
            r,events,healthy=self.run_switch(mode)
            self.assertEqual(r.returncode,7,r.stderr)
            self.assertNotIn("kill 333",events)
            self.assertFalse(healthy)

    def test_failed_reselection_or_global_proof_not_reported_healthy(self):
        for mode in ("selectfail","prooffail"):
            r,events,healthy=self.run_switch(mode)
            self.assertEqual(r.returncode,7,r.stderr)
            self.assertNotIn("EXIT_SWITCH_OK",events)
            self.assertFalse(healthy)

class LiveRefreshTest(unittest.TestCase):
    def run_refresh(self, mode):
        import os
        fn=SOURCE.split("\nlive_refresh() (",1)[1].split("\n# Preserve WARP",1)[0]
        with tempfile.TemporaryDirectory() as d:
            base=pathlib.Path(d); run=base/"run"; run.mkdir()
            (base/"countries.json").write_text("old")
            (base/"catalog-tool").write_text("#!/bin/sh\n[ \"$MODE\" != importfail ] || exit 1\nprintf new > \"$3\"\n")
            (base/"catalog-tool").chmod(0o700)
            shell="""
            BASE="$PWD"; RUN="$BASE/run"; A=999
            optional_memory_ok() { [ "$MODE" != lowmemory ]; }
            df() { printf 'Filesystem 1024-blocks Used Available Capacity Mounted\\nx 300000 100000 200000 33%% /\\n'; }
            kill() { return 0; }
            curl() {
              case "$*" in *"--socks5-hostname 127.0.0.1:1819"*) ;; *) return 8;; esac
              [ "$MODE" != downloadfail ] || return 1
              printf data > "$RUN/live-links"
              if [ "$MODE" = stop ]; then touch "$RUN/stop"; fi
            }
            live_refresh() (""" + fn + """
            live_refresh
            """
            p=subprocess.run(["sh","-u","-c",TRACE_IP+shell],cwd=d,env=dict(os.environ,MODE=mode),text=True,capture_output=True,timeout=10)
            return p,(base/"countries.json").read_text(),(run/"live-state").read_text().strip(),(run/"live-links").exists(),(run/"live-catalog").exists()

    def test_success_and_atomic_cleanup(self):
        p,catalog,status,raw,temp=self.run_refresh("ok")
        self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual((catalog,status,raw,temp),("new","OK",False,False))

    def test_preserve_old_on_failure_and_stop(self):
        for mode,state in (("downloadfail","FAILED"),("importfail","FAILED"),("stop","CANCELLED"),("lowmemory","FAILED")):
            p,catalog,status,raw,temp=self.run_refresh(mode)
            self.assertNotEqual(p.returncode,0)
            self.assertEqual((catalog,status,raw,temp),("old",state,False,False))

class SubscriptionRefreshTest(unittest.TestCase):
    def run_subscription(self, mode):
        import os
        fn=SOURCE.split("\nsubscription_refresh() (",1)[1].split("\nlive_refresh() (",1)[0]
        with tempfile.TemporaryDirectory() as d:
            base=pathlib.Path(d); run=base/"run"; run.mkdir()
            (base/"personal.json").write_text("old")
            (base/"countries.json").write_text("public")
            (run/"sub-request").write_text("https://example.com/sub?token=test\n")
            (base/"catalog-tool").write_text("#!/bin/sh\n[ \"$MODE\" != importfail ] || exit 1\nprintf new > \"$3\"\n")
            (base/"catalog-tool").chmod(0o700)
            shell="""
            BASE="$PWD"; RUN="$BASE/run"; A=999
            optional_memory_ok() { [ "$MODE" != lowmemory ]; }
            df() { printf 'Filesystem 1024-blocks Used Available Capacity Mounted\\nx 300000 100000 200000 33%% /\\n'; }
            kill() { return 0; }
            curl() {
              case "$*" in *"--socks5-hostname 127.0.0.1:1819"*) ;; *) return 8;; esac
              [ "$MODE" != downloadfail ] || return 1
              printf data > "$RUN/sub-body"
              if [ "$MODE" = stop ]; then touch "$RUN/stop"; fi
              if [ "$MODE" = redirect ]; then printf 302; else printf 200; fi
            }
            subscription_refresh() (""" + fn + """
            subscription_refresh
            """
            p=subprocess.run(["sh","-u","-c",TRACE_IP+shell],cwd=d,env=dict(os.environ,MODE=mode),text=True,capture_output=True,timeout=10)
            self.assertEqual((base/"countries.json").read_text(),"public")
            self.assertFalse(any((run/x).exists() for x in ("sub-request","sub-body","sub-new","sub-http")))
            return p,(base/"personal.json").read_text(),(run/"sub-state").read_text().strip()

    def test_subscription_success(self):
        p,catalog,status=self.run_subscription("ok")
        self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual((catalog,status),("new","OK"))

    def test_subscription_preserves_personal_catalog(self):
        for mode,state in (("downloadfail","FAILED"),("importfail","FAILED"),("redirect","FAILED"),("stop","CANCELLED"),("lowmemory","FAILED")):
            p,catalog,status=self.run_subscription(mode)
            self.assertNotEqual(p.returncode,0)
            self.assertEqual((catalog,status),("old",state))

class StandbyStructureTest(unittest.TestCase):
    def test_isolated_bounded_probe(self):
        fn=SOURCE.split("\nstandby_probe() (",1)[1].split("\nstandby_fresh()",1)[0]
        self.assertIn("127.0.0.1:18793",fn)
        self.assertIn('"$NPROBE" -le 2',fn)
        self.assertIn('"$SIP" != "$ENTRY"',fn)
        self.assertIn('"$SLOC" = "$SC_COUNTRY"',fn)
        self.assertNotIn("ip route",fn)
        self.assertIn("wait",fn)
        self.assertIn("standby_finish",fn)

class OptionalMemoryTest(unittest.TestCase):
    def test_available_memory_threshold(self):
        fn=SOURCE.split("\noptional_memory_ok() {",1)[1].split("\nstop_standby()",1)[0]
        with tempfile.TemporaryDirectory() as d:
            base=pathlib.Path(d); info=base/"meminfo"
            # Test the actual awk predicate with its normal numeric threshold,
            # replacing only the fixed kernel path with a private fixture.
            script="optional_memory_ok() {"+fn.replace("/proc/meminfo",'"$MEMINFO"')+"\noptional_memory_ok 163840"
            import os
            for value,expected in (("MemAvailable: 163840 kB\n",0),
                                   ("MemAvailable: 163839 kB\n",1),
                                   ("MemFree: 999999 kB\n",1),
                                   ("MemAvailable: x kB\n",1),
                                   ("MemAvailable: 999999 kB\nMemAvailable: 999999 kB\n",1)):
                info.write_text(value)
                p=subprocess.run(["sh","-u","-c",script],env=dict(os.environ,MEMINFO=str(info)),capture_output=True,text=True,timeout=5)
                self.assertEqual(p.returncode,expected,p.stderr)

class SeedFallbackTest(unittest.TestCase):
    def test_seed_selection_keeps_cache(self):
        fn=SOURCE.split('\nPUBLIC="$BASE/countries.json"',1)[1].split('\nsay()',1)[0]
        with tempfile.TemporaryDirectory() as d:
            base=pathlib.Path(d)
            (base/"seed.json").write_text("seed")
            shell='BASE="$PWD"\nPUBLIC="$BASE/countries.json"'+fn+'\nprintf "%s" "$PUBLIC"'
            p=subprocess.run(["sh","-eu","-c",TRACE_IP+shell],cwd=d,text=True,capture_output=True,check=True)
            self.assertEqual(p.stdout,str(base/"seed.json"))
            (base/"countries.json").write_text("cache")
            p=subprocess.run(["sh","-eu","-c",TRACE_IP+shell],cwd=d,text=True,capture_output=True,check=True)
            self.assertEqual(p.stdout,str(base/"countries.json"))

if __name__ == "__main__":
    unittest.main()
