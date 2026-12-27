"""Offline bootstrap tests using synthetic archives and a mock WARP service."""
import hashlib
import pathlib
import shlex
import subprocess
import tarfile
import tempfile
import unittest
import zipfile

SOURCE = pathlib.Path("scripts/setup_bundled.sh").read_text()
PROBE = pathlib.Path("scripts/setup_probe.sh").read_text()
SRC_PATH = "/media/developer/apps/usr/palm/applications/com.novatunnel.tv/backend"
SECOND_PATH = "/media/cryptofs/apps/usr/palm/applications/com.novatunnel.tv/backend"

class SetupTest(unittest.TestCase):
    def run_case(self, mode, arch="aarch64", iface="eth0"):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            base, src, files = (root/x for x in ("base","bundle","fixtures"))
            src.mkdir(); files.mkdir()
            (src/"controller.sh").write_text("#!/bin/sh\ncase \"$1\" in version) echo 0.9.33;; status) echo OFF;; catalog) echo BACKEND\\|0.9.33;; esac\n")
            (src/"catalog-tool").write_text("#!/bin/sh\nexit 0\n")
            (src/"catalog-tool-armv7").write_text("#!/bin/sh\nexit 0\n")
            (src/"seed.json").write_text("[]")
            xray = files/"xray"; xray.write_text("#!/bin/sh\nexit 0\n")
            aether = files/"aether"
            aether.write_text("""#!/bin/sh
if [ "$1" = --version ]; then exit 0; fi
while [ "$#" -gt 1 ]; do
  if [ "$1" = --masque-config ]; then printf 'private test identity\\n' > "$2"; break; fi
  shift
done
while :; do sleep 1; done
""")
            hev=files/"hev"; hev.write_text("#!/bin/sh\nexit 0\n")
            with zipfile.ZipFile(files/"xray.zip","w") as z: z.write(xray,"xray")
            with tarfile.open(files/"aether.tar.gz","w:gz") as t: t.add(aether,arcname="aether")
            shell=SOURCE.replace("BASE=/var/lib/novatunnel-tv","BASE="+shlex.quote(str(base)))
            shell=shell.replace(SRC_PATH,str(src)).replace(SECOND_PATH,str(root/"missing"))
            shell=shell.replace("[ -c /dev/net/tun ]","true")
            for token,name in (("@CONTROLLER_SHA@","controller.sh"),("@CATALOG_SHA@","catalog-tool"),("@CATALOG_ARM_SHA@","catalog-tool-armv7"),("@SEED_SHA@","seed.json")):
                shell=shell.replace(token,hashlib.sha256((src/name).read_bytes()).hexdigest())
            for line in SOURCE.splitlines():
                if line.startswith("fetch "):
                    _,url,name,digest,limit=shlex.split(line)
                    shell=shell.replace(digest,hashlib.sha256((files/name).read_bytes()).hexdigest())
            shell=shell.replace("@SPACE_ARM64@","8 64 64 64 64 4").replace("@SPACE_ARMV7@","8 64 64 64 64 4")
            if mode=="hash": (files/"xray.zip").write_bytes(b"corrupt")
            if mode=="existing":
                base.mkdir(mode=0o700)
                (base/"aether-masque.toml").write_text("keep me")
            if mode=="busy":
                base.mkdir(mode=0o700); (base/"run").mkdir()
            mocks = """
id(){ echo 0; }
uname(){ echo aarch64; }
stat(){ echo 0:700; }
df(){ printf 'filesystem blocks used available capacity mounted\\nmock 999999 1 999998 1%% /\\n'; }
ip(){
  case "$*" in
    "link show novatvtest") return 1;;
    "-4 route show default") echo 'default via 192.0.2.1 dev eth0';;
    *) return 0;;
  esac
}
awk(){ case "$*" in *'/proc/net/tcp'*) return 1;; *) command awk "$@";; esac; }
curl(){
  case "$*" in
    *'cdn-cgi/trace'*) [ -s "$W/aether-masque.toml" ] && printf 'warp=on\\n';;
    *) for arg in "$@"; do case "$arg" in *Xray-linux-arm64-v8a.zip|*Xray-linux-arm32-v7a.zip) name=xray.zip;; *aether-linux-aarch64-musl.tar.gz|*aether-linux-armv7-musl.tar.gz) name=aether.tar.gz;; *hev-socks5-tunnel-linux-arm64|*hev-socks5-tunnel-linux-arm32) name=hev;; esac; done
       case "$name" in aether.tar.gz) [ ! -e "$W/xray.zip" ] || return 99;; hev) [ ! -e "$W/aether.tar.gz" ] || return 99;; esac
       cp "$FIXTURES/$name" "$W/$name";;
  esac
}
"""
            mocks=mocks.replace("echo aarch64","echo "+arch).replace("dev eth0","dev "+iface)
            if mode=="warp": mocks=mocks.replace("&& printf 'warp=on\\n'","&& false") + "\nsleep(){ :; }\n"
            if mode=="space": mocks=mocks.replace("999998","30000")
            if mode=="small": mocks=mocks.replace("999998","40960")
            if mode=="route": mocks=mocks.replace("*) return 0;;","*) echo '0.0.0.0/1 dev novatvtest';;")
            shell=shell.replace("export PATH","export PATH\nFIXTURES="+shlex.quote(str(files))+"\n"+mocks)
            if mode.startswith("crash"):
                # Simulate hard power loss after an actual committed rename.
                target={"crash_xray":"xray","crash_identity":"aether-masque.toml","crash_controller":"controller.sh"}[mode]
                crash=shell.replace('mv "$W/$f" "$BASE/$f" || die "Component installation failed"; fi','mv "$W/$f" "$BASE/$f" || die "Component installation failed"; if [ "$f" = "'+target+'" ]; then kill -9 $$; fi; fi')
                interrupted=subprocess.run(["sh","-c",crash],capture_output=True,text=True,timeout=20)
                self.assertEqual(interrupted.returncode,-9,interrupted.stdout+interrupted.stderr)
                self.assertTrue((base/".setup-transaction").exists())
                self.assertTrue((base/target).exists())
                # Probe must never advertise an installed controller while transaction remains.
                probe=PROBE.replace("BASE=/var/lib/novatunnel-tv","BASE="+shlex.quote(str(base)))
                probe=probe.replace('RUN="$BASE/run"','RUN="$BASE/run"\nid(){ echo 0; }\nstat(){ echo 0:700; }\nip(){ return 0; }')
                out=subprocess.run(["sh","-c",probe,"sh","status"],capture_output=True,text=True,check=True)
                self.assertTrue(out.stdout.startswith("SETUP_ERROR:"),out.stdout+out.stderr)
                self.assertFalse((base/"run").exists(),out.stdout+out.stderr)
                # Resume should not download or register again.
                shell=shell.replace('curl(){','curl(){ return 99; }\nunused_curl(){',1)
                mode="ok"
            p=subprocess.run(["sh","-c",shell],capture_output=True,text=True,timeout=20)
            names=("xray","aether","hev","catalog-tool","controller.sh","aether-masque.toml","seed.json")
            if mode in ("ok","small"):
                self.assertEqual(p.returncode,0,p.stdout+p.stderr)
                for f in names: self.assertTrue((base/f).is_file(),f)
                self.assertEqual((base/"aether-masque.toml").read_text(),"private test identity\n")
                self.assertEqual((base/"aether-masque.toml").stat().st_mode&0o777,0o600)
                self.assertFalse((base/"run").exists())
            elif mode=="existing":
                self.assertIn("Existing or partial installation",p.stdout)
                self.assertEqual((base/"aether-masque.toml").read_text(),"keep me")
                self.assertFalse((base/"controller.sh").exists())
            elif mode=="busy":
                self.assertIn("Another operation is active",p.stdout)
                self.assertTrue((base/"run").is_dir())
            else:
                self.assertNotEqual(p.returncode,0,p.stdout+p.stderr)
                self.assertTrue((base/"setup-error").exists())
                if mode=="space": self.assertIn("Free space: 29 MiB; need 37 MiB (setup)",(base/"setup-error").read_text())
                for f in names: self.assertFalse((base/f).exists(),f)
                self.assertFalse((base/"run").exists())
            probe=PROBE.replace("BASE=/var/lib/novatunnel-tv","BASE="+shlex.quote(str(base)))
            probe=probe.replace("RUN=\"$BASE/run\"","RUN=\"$BASE/run\"\nid(){ echo 0; }")
            out=subprocess.run(["sh","-c",probe,"sh","status"],capture_output=True,text=True,check=True).stdout.strip()
            if mode in ("ok","small"): self.assertEqual(out,"OFF")
            elif mode in ("hash","warp","route","space"): self.assertTrue(out.startswith("SETUP_ERROR:"),out)

    def test_interrupted_first_commit(self):self.run_case("crash_xray")
    def test_interrupted_identity_commit(self):self.run_case("crash_identity")
    def test_interrupted_controller_commit(self):self.run_case("crash_controller")
    def test_fresh_setup(self): self.run_case("ok")
    def test_armv7_setup(self): self.run_case("ok","armv7l")
    def test_wifi_arm64(self): self.run_case("ok","aarch64","wlan0")
    def test_wifi_armv7(self): self.run_case("ok","armv7l","wlan1")
    def test_small_partition(self): self.run_case("small","armv7l")
    def test_low_space(self): self.run_case("space")
    def test_checksum_failure(self): self.run_case("hash")
    def test_preserve_identity(self): self.run_case("existing")
    def test_busy(self): self.run_case("busy")
    def test_route_guard(self): self.run_case("route")
    def test_warp_failure(self): self.run_case("warp")

if __name__=="__main__":
    unittest.main()
