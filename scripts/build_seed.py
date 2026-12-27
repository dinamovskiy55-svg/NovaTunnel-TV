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

    # Separate discovery feed: supplemental sources are optional, primary
    # source is already validated above. No third-party JSON is trusted.
    sources = []
    for i, url in enumerate((
        "https://radarhub.top/v2ray.txt",
        "https://raw.githubusercontent.com/Idolvpn/Automate-V2ray-Config-Collector/main/configs/mix_sub.txt",
        "https://raw.githubusercontent.com/drmikecrypto/PulseConfigs/main/verified/configs_base64.txt",
        "https://raw.githubusercontent.com/mrdevmohamed/v2ray-configs/main/All_Configs_Sub.txt",
        "https://raw.githubusercontent.com/MatinGhanbari/v2ray-configs/main/subscriptions/v2ray/super-sub.txt",
        "https://raw.githubusercontent.com/Mahdi0024/ProxyCollector/master/sub/proxies.txt",
    )):
        target = work / ("extra-" + str(i))
        try:
            subprocess.run(["curl","-4fsSL","--proto","=https","--proto-redir","=https","--connect-timeout","5","--max-time","20","--max-filesize","4194304",url,"-o",str(target)],check=True)
            sources.append(str(target))
        except subprocess.CalledProcessError:
            print("Optional discovery source unavailable:", i)
    subprocess.run([str(dist/"catalog-tool-host"),"discovery-feed",str(dist/"discovery.txt"),*sources,str(raw)],check=True)
    print("Validated discovery feed:",(dist/"discovery.txt").stat().st_size,"bytes")
