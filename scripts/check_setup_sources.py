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
assert len(assets)==3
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
        assert data[:6]==b"\x7fELF\x02\x01" and int.from_bytes(data[18:20],"little")==183, "Not an ARM64 ELF: "+name
        print("Verified",name,expected)
