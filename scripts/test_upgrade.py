"""Offline test of the actual bundled updater, with mock routes and private temp files."""
import hashlib
import os
import shutil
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
            new = b"#!/bin/sh\nprintf '%s\\n' 0.9.36\n"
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
            if mode in ("retain","lowspace"):
                for n in range(4):
                    backup=base/("backup."+"%06d"%n);backup.mkdir(mode=0o700)
                    for name in ("controller.sh","catalog-tool","xray","aether","hev","seed.json","countries.json","personal.json"):
                        shutil.copy2(base/name,backup/name)
                    os.utime(backup,(100+n,100+n))
                unknown=base/"backup.CUSTOM";unknown.mkdir(mode=0o700)
                (unknown/"note.txt").write_text("do not remove")
                (base/"private-alpha-backup").write_text(str(base/"backup.000003")+"\n")
            if mode=="busy":
                (base/"run").mkdir()
            mocks = """
id(){ echo 0; }
uname(){ echo aarch64; }
stat(){ echo 0:700; }
sync(){ :; }
ip(){ if [ "$1" = link ] && [ "$#" -gt 2 ]; then return 1; fi; return 0; }
"""
            mocks=mocks.replace("echo aarch64","echo "+arch)
            if mode=="movefail":
                mocks += '\nmv(){ case "$2" in */base/aether) case "$1" in */.upgrade.*/aether) if [ ! -f "$BASE/.move-failed" ]; then touch "$BASE/.move-failed"; return 1; fi;; esac;; esac; command mv "$@"; }\n'
            if mode=="lowspace":
                mocks+="\ndf(){ printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\nmock 1000 900 100 90%% /\n'; }\n"
            if mode=="route":
                mocks=mocks.replace("return 0; }","echo '0.0.0.0/1 dev novatvtest'; return 0; }")
            shell=shell.replace("export PATH","export PATH\n"+mocks)
            if mode in ("crash","tamper","crash_pre"):
                crash_shell=shell.replace("export PATH\n","export PATH\n"+'mv(){ command mv "$@" || return $?; case "$2" in */base/xray) kill -KILL $$;; esac; }\n',1)
                if mode=="crash_pre":
                    # Kill at the first component staging copy, before transaction marker.
                    crash_shell=shell.replace("export PATH\n","export PATH\n"+'cp(){ case "$2" in */.upgrade.*/*) kill -KILL $$;; esac; command cp "$@"; }\n',1)
                crash=subprocess.run(["sh","-c",crash_shell],capture_output=True,text=True,timeout=10)
                self.assertNotEqual(crash.returncode,0)
                tx=base/".upgrade-transaction"
                if mode=="crash_pre":
                    self.assertFalse(tx.exists());self.assertEqual((base/"xray").read_bytes(),old);self.assertEqual((base/"run"/"upgrade-managed").read_text().strip(),"NOVA_JOURNAL_V1")
                else:
                    self.assertTrue(tx.exists())
                    backup_name=tx.read_text().split()[0]
                    self.assertTrue((base/backup_name/"backup.sha256").exists())
                    self.assertEqual((base/"xray").read_bytes(),xray)
                    if mode=="tamper":(base/backup_name/"xray").write_bytes(b"tampered")
            p=subprocess.run(["sh","-c",shell],capture_output=True,text=True,timeout=10)
            success=mode in ("ok","incremental","crash","crash_pre","retain")
            self.assertEqual(p.returncode==0,success,p.stdout+p.stderr)
            if mode=="tamper":
                self.assertTrue((base/".upgrade-transaction").exists())
                self.assertIn("recovery failed",p.stdout)
                self.assertEqual((base/"aether-masque.toml").read_text(),"private identity")
                return
            self.assertFalse((base/".upgrade-transaction").exists())
            if mode=="crash_pre":self.assertFalse(list(base.glob(".upgrade.??????")))
            if mode=="retain":
                recognized=[q for q in base.glob("backup.*") if q.name!="backup.CUSTOM"]
                self.assertEqual(len(recognized),2)
                self.assertEqual((base/"backup.CUSTOM"/"note.txt").read_text(),"do not remove")
            if mode=="lowspace":
                self.assertIn("Not enough space",p.stdout)
                self.assertEqual((base/"backup.CUSTOM"/"note.txt").read_text(),"do not remove")
            self.assertEqual((base/"controller.sh").read_bytes(),new if success else old)
            self.assertEqual((base/"catalog-tool").read_bytes(),helper if success else old)
            self.assertEqual((base/"xray").read_bytes(),xray if success else old)
            self.assertEqual((base/"aether").read_bytes(),aether if success else old)
            self.assertEqual((base/"hev").read_bytes(),hev if success else old)
            self.assertEqual((base/"aether-masque.toml").read_text(),"private identity")
            self.assertEqual((base/"countries.json").read_text(),"existing catalog")
            self.assertEqual((base/"personal.json").read_text(),"existing private catalog")
            self.assertEqual((base/"dns-mode").read_text(),"OFF")
            self.assertEqual((base/"seed.json").read_text(),"new seed" if success else "old seed")
            if success:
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
    def test_power_loss_recovery(self): self.run_case("crash")
    def test_power_loss_before_replace(self): self.run_case("crash_pre")
    def test_tampered_backup_refuses_recovery(self): self.run_case("tamper")
    def test_backup_retention(self): self.run_case("retain")
    def test_low_space_abort(self): self.run_case("lowspace")

if __name__=="__main__":
    unittest.main()
