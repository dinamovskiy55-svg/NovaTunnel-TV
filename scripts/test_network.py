"""Offline test of physical-route parsing in all entry points."""
import pathlib
import subprocess
import unittest

class NetworkTests(unittest.TestCase):
    def check(self, source, route, expect):
        func=source.split("network_path() {",1)[1].split("\n}",1)[0]
        body="network_path() {"+func+"\n}\nip(){ printf '%s\\n' \"$ROUTE\"; }\nnetwork_path"
        r=subprocess.run(["sh","-c",body],env={"PATH":"/usr/bin:/bin","ROUTE":route},capture_output=True,text=True)
        if expect is None:self.assertNotEqual(r.returncode,0,route)
        else:self.assertEqual((r.returncode,r.stdout.strip()),(0,expect))
    def test_interfaces(self):
        for path in ["controller.sh","scripts/install.sh","scripts/setup_bundled.sh"]:
            source=pathlib.Path(path).read_text()
            for route,expect in [
                ("default via 192.168.1.1 dev eth0","192.168.1.1 eth0"),
                ("default via 192.168.1.1 dev wlan0 metric 100","192.168.1.1 wlan0"),
                ("default via 10.0.0.1 dev wlan1 proto dhcp","10.0.0.1 wlan1"),
                ("",None),("default dev wlan0",None),
                ("default via 192.168.1.1 dev novatvtest",None),
                ("default via 192.168.1.999 dev wlan0",None),
                ("default via 192.168.1.1 dev wlan0 linkdown",None),
                ("default via 192.168.1.1 dev eth0\ndefault via 10.0.0.1 dev wlan0",None),
            ]:
                with self.subTest(path=path,route=route):self.check(source,route,expect)
if __name__=="__main__":unittest.main()
