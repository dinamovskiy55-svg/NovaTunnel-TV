"""Offline test of the actual bundled updater, with mock routes and private temp files."""
import hashlib
import pathlib
import subprocess
import tempfile
import unittest

SOURCE = pathlib.Path("scripts/upgrade_bundled.sh").read_text()
SRC_PATH = "/media/developer/apps/usr/palm/applications/com.novatunnel.tv/backend"
SECOND_PATH = "/media/cryptofs/apps/usr/palm/applications/com.novatunnel.tv/backend"

class UpgradeTest(unittest.TestCase):
    def run_case(self, mode, arch="aarch64"):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            base = root / "base"
            src = root / "bundle"
            base.mkdir(mode=0o700)
            src.mkdir()
            old = b"#!/bin/sh\nprintf '%s\\n' 0.6.1\n"
            new = b"#!/bin/sh\nprintf '%s\\n' 0.7.4\n"
            helper = b"#!/bin/sh\nexit 0\n"
            for name in ("controller.sh", "catalog-tool", "xray", "aether", "hev"):
                p = base/name
                p.write_bytes(old)
                p.chmod(0o700)
            (base/"aether-masque.toml").write_text("private identity")
            (base/"countries.json").write_text("existing catalog")
            (src/"controller.sh").write_bytes(old if mode=="rollback" else new)
            (src/"catalog-tool").write_bytes(helper)
            (src/"catalog-tool-armv7").write_bytes(helper)
            shell = SOURCE.replace("BASE=/var/lib/novatunnel-tv", "BASE="+str(base))
            shell = shell.replace(SRC_PATH,str(src)).replace(SECOND_PATH,str(root/"missing"))
            for token,name in (("@CONTROLLER_SHA@","controller.sh"),("@CATALOG_SHA@","catalog-tool"),("@CATALOG_ARM_SHA@","catalog-tool-armv7")):
                shell = shell.replace(token,hashlib.sha256((src/name).read_bytes()).hexdigest())
            if mode=="corrupt":
                (src/"catalog-tool").write_bytes(b"corrupt")
            if mode=="busy":
                (base/"run").mkdir()
            mocks = """
id(){ echo 0; }
uname(){ echo aarch64; }
stat(){ echo 0:700; }
ip(){ if [ "$1" = link ]; then return 1; fi; return 0; }
"""
            mocks=mocks.replace("echo aarch64","echo "+arch)
            if mode=="route":
                mocks=mocks.replace("return 0; }","echo '0.0.0.0/1 dev novatvtest'; return 0; }")
            shell=shell.replace("export PATH","export PATH\n"+mocks)
            p=subprocess.run(["sh","-c",shell],capture_output=True,text=True,timeout=10)
            self.assertEqual(p.returncode==0,mode=="ok",p.stdout+p.stderr)
            self.assertEqual((base/"controller.sh").read_bytes(),new if mode=="ok" else old)
            self.assertEqual((base/"catalog-tool").read_bytes(),helper if mode=="ok" else old)
            self.assertEqual((base/"aether-masque.toml").read_text(),"private identity")
            self.assertEqual((base/"countries.json").read_text(),"existing catalog")
            self.assertEqual((base/"run").exists(),mode=="busy")
    def test_success(self): self.run_case("ok")
    def test_armv7(self): self.run_case("ok","armv7l")
    def test_integrity(self): self.run_case("corrupt")
    def test_active_session(self): self.run_case("busy")
    def test_existing_route(self): self.run_case("route")
    def test_rollback(self): self.run_case("rollback")

if __name__=="__main__":
    unittest.main()
