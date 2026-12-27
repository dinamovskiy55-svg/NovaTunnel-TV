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
            (run/"pid").unlink();(run/"state").unlink();run.rmdir()
            self.assertEqual(call("status"),"OFF")
            self.assertEqual(call("traffic"),"TRAFFIC_ERROR")
if __name__=="__main__": unittest.main()
