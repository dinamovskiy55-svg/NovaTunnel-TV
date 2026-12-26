"""Verify the exact upstream downloads required by the fresh-TV setup.
Run in CI, never register a WARP identity or execute upstream binaries here.
"""
import hashlib
import pathlib
import shlex
import subprocess
import tempfile
import tarfile
import zipfile

source=pathlib.Path("scripts/setup_bundled.sh").read_text()
assets=[shlex.split(line)[1:] for line in source.splitlines() if line.startswith("fetch ")]
assert len(assets)==6
with tempfile.TemporaryDirectory() as d:
    for url,name,expected in assets:
        path=pathlib.Path(d)/name
        subprocess.run(["curl","-fsSL","--proto","=https","--proto-redir","=https","--max-time","120","--max-filesize","104857600",url,"-o",str(path)],check=True)
        assert hashlib.sha256(path.read_bytes()).hexdigest()==expected, "Upstream checksum mismatch: "+name
        if name=="xray.zip":
            with zipfile.ZipFile(path) as z:
                assert "xray" in z.namelist()
                data=z.read("xray")[:64]
        elif name=="aether.tar.gz":
            with tarfile.open(path,"r:gz") as t:
                member=t.getmember("aether")
                assert member.isfile()
                data=t.extractfile(member).read(64)
        else:
            with path.open("rb") as f: data=f.read(64)
        arm32=any(s in url for s in ("arm32","armv7"))
        expected_class, expected_machine=(1,40) if arm32 else (2,183)
        assert data[:4]==b"\x7fELF" and data[4:6]==bytes([expected_class,1]) and int.from_bytes(data[18:20],"little")==expected_machine, "Wrong ELF architecture: "+url
        print("Verified",name,expected)
