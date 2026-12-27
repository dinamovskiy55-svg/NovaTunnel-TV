"""Build the Homebrew feed from the exact successful CI package."""
import hashlib
import json
import pathlib
import re
import shutil
import sys

bundle, dest = map(pathlib.Path, sys.argv[1:3])
version = sys.argv[3]
assert re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
app_id = "com.novatunnel.tv"
filename = f"{app_id}_{version}_all.ipk"
matches = list(bundle.rglob(filename))
assert len(matches) == 1, "Expected exactly one IPK"
ipk = matches[0]
digest = hashlib.sha256(ipk.read_bytes()).hexdigest()
sums = (ipk.parent / "SHA256SUMS").read_text().splitlines()
assert any(line.split() == [digest, filename] for line in sums), "Checksum mismatch"
source = "https://github.com/dinamovskiy55-svg/NovaTunnel-TV"
channel = sys.argv[4] if len(sys.argv)>4 else "homebrew"
assert channel in ("homebrew", "homebrew-preview")
base = source + "/releases/download/" + channel + "/"
title = "NovaTunnel TV"
description = "VPN interface for rooted LG webOS. Requires separately installed NovaTunnel network modules. IPv6 and DNS may bypass VPN."
manifest = dict(id=app_id, version=version, type="web", title=title,
    appDescription=description, sourceUrl=source, iconUri=base+"icon.png",
    rootRequired=True, ipkUrl=base+filename, ipkHash={"sha256":digest},
    ipkSize=ipk.stat().st_size)
feed = {"paging":{"page":1,"count":1,"maxPage":1,"itemsTotal":1,"prevUrl":None,"nextUrl":None},
        "packages":[{"id":app_id,"title":title,"iconUri":base+"icon.png",
                     "shortDescription":description,"manifest":manifest}]}
dest.mkdir(exist_ok=True)
shutil.copyfile(ipk,dest/filename)
shutil.copyfile("app/icon.png",dest/"icon.png")
(dest/"apps.json").write_text(json.dumps(feed, indent=2)+"\n")
print("Feed generated:", version, digest)
