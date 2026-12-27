"""Check emitted old and new profile shapes against actual upstream core."""
import base64, json, hashlib, pathlib, subprocess, tempfile, zipfile
URL="https://github.com/XTLS/Xray-core/releases/download/v26.12.22/Xray-linux-64.zip"
SHA="70d9c5eaee8950b117c1a00ee118ae1e65d3bfd4217c7447a4b37b0cb9d7d34e"
with tempfile.TemporaryDirectory() as temp:
    d=pathlib.Path(temp); archive=d/"xray.zip"
    subprocess.run(["curl","-fsSL","--proto","=https","--proto-redir","=https","--max-time","120",URL,"-o",str(archive)],check=True)
    assert hashlib.sha256(archive.read_bytes()).hexdigest()==SHA
    xray=d/"xray"
    with zipfile.ZipFile(archive) as z: xray.write_bytes(z.read("xray"))
    xray.chmod(0o700)
    tool=d/"catalog-tool"
    subprocess.run(["go","build","-o",str(tool),"main.go","health.go","engine.go","power.go"],cwd="catalog",check=True)
    links=d/"links"; cat=d/"countries.json"; run=d/"run"; run.mkdir()
    prefix="vless://11111111-2222-4333-8444-555555555555@example.com:443?security=tls&type="
    entries=[prefix+"tcp",prefix+"ws&path=%2Fx",prefix+"grpc&serviceName=example",prefix+"httpupgrade&path=%2Fx",prefix+"xhttp&mode=auto&path=%2Fx","trojan://test-password@example.com:443?security=tls&type=tcp",prefix.replace("security=tls","security=reality")+"tcp&pbk="+"A"*43+"&sid=abcdef&sni=example.com"]
    lines=[x+"#🇺🇦 test" for x in entries]
    enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip("=")
    lines.append("ss://"+enc(b"aes-128-gcm:test-password")+"@example.com:443#🇺🇦")
    lines.append("vmess://"+enc(json.dumps({"v":"2","ps":"🇺🇦","add":"example.com","port":443,"id":"11111111-2222-4333-8444-555555555555","aid":0,"net":"ws","path":"/","tls":"tls"}).encode()))
    links.write_text("\n".join(lines),encoding="utf-8")
    subprocess.run([str(tool),"import",str(links),str(cat)],check=True)
    for mode in ("OFF","CF","GOOGLE","QUAD9"):
        (d/"dns-mode").write_text(mode+"\n")
        subprocess.run([str(tool),"scan-prepare",str(cat),"UA",str(d/"health-v2.tsv"),str(run)],check=True)
        assert len(list(run.glob("candidate-*.json")))==len(lines)
        subprocess.run([str(tool),"warp-prepare",str(run)],check=True)
        for cfg in run.glob("candidate-*.json"):
            subprocess.run([str(xray),"run","-test","-c",str(cfg)],check=True)
            cfg.unlink()
        for meta in run.glob("candidate-*.meta"): meta.unlink()
