"""Build a small, untrusted public catalog snapshot using the real strict importer."""
import hashlib
import json
import pathlib
import subprocess
import tempfile
from collections import Counter

URL = "https://raw.githubusercontent.com/justVisiting992/xray-Config-Collector/main/mixed_iran.txt"
dist = pathlib.Path("dist").resolve()
dist.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory() as work:
    work = pathlib.Path(work)
    raw, parsed = work / "links", work / "parsed.json"
    subprocess.run(["curl","-4fsSL","--proto","=https","--proto-redir","=https","--connect-timeout","15","--max-time","60","--retry","4","--retry-delay","3","--retry-max-time","180","--max-filesize","16777216",URL,"-o",str(raw)],check=True)
    subprocess.run([str(dist/"catalog-tool-host"),"import",str(raw),str(parsed)],check=True)
    profiles = json.loads(parsed.read_text())
    counts = Counter()
    seed = []
    for p in profiles:
        country = p["Country"]
        if country in ("AA","ZZ") or counts[country]>=8:
            continue
        seed.append(p)
        counts[country]+=1
        if len(seed)>=512:
            break
    data = json.dumps(seed,ensure_ascii=True,separators=(",",":")).encode()
    assert seed and len(data)<=2*1024*1024
    (dist/"seed.json").write_bytes(data)
    print("Bundled public seed:",len(seed),"profiles,",len(counts),"countries; source SHA256",hashlib.sha256(raw.read_bytes()).hexdigest())
