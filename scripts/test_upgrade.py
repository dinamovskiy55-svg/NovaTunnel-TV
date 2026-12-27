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
            old = b"#!/bin/sh\nprintf '%s\\n' 0.8.0\n"
            new = b"#!/bin/sh\nprintf '%s\\n' 0.9.22\n"
            helper = b"#!/bin/sh\nexit 0\n"
            xray = b"#!/bin/sh\nprintf '%s\\n' 'Xray 26.12.22'\n"
            for name in ("controller.sh", "catalog-tool", "xray", "aether", "hev"):
                p = base/name
                p.write_bytes(old)
                p.chmod(0o700)
            (base/"aether-masque.toml").write_text("private identity")
            (base/"countries.json").write_text("existing catalog")
            (base/"personal.json").write_text("existing private catalog")
            (base/"dns-mode").write_text("OFF")
            (base/"seed.json").write_text("old seed")
            (src/"seed.json").write_text("new seed")
            (src/"controller.sh").write_bytes(old if mode=="rollback" else new)
            (src/"catalog-tool").write_bytes(helper)
            (src/"catalog-tool-armv7").write_bytes(helper)
            (src/"xray-arm64").write_bytes(xray)
            (src/"xray-armv7").write_bytes(xray)
            aether=b"#!/bin/sh\nexit 0\n"
            hev=b"#!/bin/sh\nexit 0\n"
            for cpu in ("arm64","armv7"):
                (src/("aether-"+cpu)).write_bytes(aether)
                (src/("hev-"+cpu)).write_bytes(hev)
            shell = SOURCE.replace("BASE=/var/lib/novatunnel-tv", "BASE="+str(base))
            shell = shell.replace(SRC_PATH,str(src)).replace(SECOND_PATH,str(root/"missing"))
            for token,name in (("@CONTROLLER_SHA@","controller.sh"),("@CATALOG_SHA@","catalog-tool"),("@CATALOG_ARM_SHA@","catalog-tool-armv7"),("@XRAY_ARM64_SHA@","xray-arm64"),("@XRAY_ARMV7_SHA@","xray-armv7"),("@SEED_SHA@","seed.json")):
                shell = shell.replace(token,hashlib.sha256((src/name).read_bytes()).hexdigest())
            for core in ("aether","hev"):
                for cpu in ("arm64","armv7"):
                    shell=shell.replace("@"+core.upper()+"_"+cpu.upper()+"_SHA@",hashlib.sha256((src/(core+"-"+cpu)).read_bytes()).hexdigest())
            if mode=="incremental":
                for name, source in (("xray","xray-arm64"),("aether","aether-arm64"),("hev","hev-arm64")):
                    (base/name).write_bytes((src/source).read_bytes())
                unchanged = {name:(base/name).stat().st_ino for name in ("xray","aether","hev")}
            if mode=="corecorrupt":
                (src/"aether-arm64").write_bytes(b"corrupt")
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
            if mode=="movefail":
                mocks += '\nmv(){ case "$2" in */base/aether) case "$1" in */.upgrade.*/aether) if [ ! -f "$BASE/.move-failed" ]; then touch "$BASE/.move-failed"; return 1; fi;; esac;; esac; command mv "$@"; }\n'
            if mode=="route":
                mocks=mocks.replace("return 0; }","echo '0.0.0.0/1 dev novatvtest'; return 0; }")
            shell=shell.replace("export PATH","export PATH\n"+mocks)
            p=subprocess.run(["sh","-c",shell],capture_output=True,text=True,timeout=10)
            self.assertEqual(p.returncode==0,mode in ("ok","incremental"),p.stdout+p.stderr)
            self.assertEqual((base/"controller.sh").read_bytes(),new if mode in ("ok","incremental") else old)
            self.assertEqual((base/"catalog-tool").read_bytes(),helper if mode in ("ok","incremental") else old)
            self.assertEqual((base/"xray").read_bytes(),xray if mode in ("ok","incremental") else old)
            self.assertEqual((base/"aether").read_bytes(),aether if mode in ("ok","incremental") else old)
            self.assertEqual((base/"hev").read_bytes(),hev if mode in ("ok","incremental") else old)
            self.assertEqual((base/"aether-masque.toml").read_text(),"private identity")
            self.assertEqual((base/"countries.json").read_text(),"existing catalog")
            self.assertEqual((base/"personal.json").read_text(),"existing private catalog")
            self.assertEqual((base/"dns-mode").read_text(),"OFF")
            self.assertEqual((base/"seed.json").read_text(),"new seed" if mode in ("ok","incremental") else "old seed")
            if mode in ("ok","incremental"):
                backup=pathlib.Path((base/"private-alpha-backup").read_text().strip())
                self.assertEqual((backup/"controller.sh").read_bytes(),old)
                self.assertEqual((backup/"aether").read_bytes(),aether if mode=="incremental" else old)
                self.assertEqual((backup/"hev").read_bytes(),hev if mode=="incremental" else old)
                if mode=="incremental":
                    for name, ino in unchanged.items():
                        self.assertEqual((base/name).stat().st_ino,ino)
                        self.assertEqual((backup/name).stat().st_ino,ino)
                self.assertEqual((backup/"personal.json").read_text(),"existing private catalog")
                self.assertEqual((backup/"seed.json").read_text(),"old seed")
            if mode=="rollback":
                backups=list(base.glob("backup.*"))
                self.assertEqual(len(backups),1)
                self.assertEqual((backups[0]/"controller.sh").read_bytes(),old)
            self.assertEqual((base/"run").exists(),mode=="busy")
    def test_success(self): self.run_case("ok")
    def test_incremental(self): self.run_case("incremental")
    def test_armv7(self): self.run_case("ok","armv7l")
    def test_integrity(self): self.run_case("corrupt")
    def test_core_integrity(self): self.run_case("corecorrupt")
    def test_active_session(self): self.run_case("busy")
    def test_existing_route(self): self.run_case("route")
    def test_rollback(self): self.run_case("rollback")
    def test_partial_move_rollback(self): self.run_case("movefail")

if __name__=="__main__":
    unittest.main()
