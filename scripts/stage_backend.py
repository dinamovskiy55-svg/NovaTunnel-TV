"""Stage the same verified backend inside the Homebrew IPK."""
import hashlib
import json
import pathlib
import shlex
import shutil
import subprocess

app = pathlib.Path("app")
dist = pathlib.Path("dist")
dst = app / "backend"
dst.mkdir(exist_ok=True)
for path in (pathlib.Path("controller.sh"), dist / "catalog-tool"):
    shutil.copyfile(path, dst / path.name)
def digest(name):
    return hashlib.sha256((dst / name).read_bytes()).hexdigest()
shell = pathlib.Path("scripts/upgrade_bundled.sh").read_text()
shell = shell.replace("@CONTROLLER_SHA@", digest("controller.sh")).replace("@CATALOG_SHA@", digest("catalog-tool"))
assert "@CONTROLLER_SHA@" not in shell and "@CATALOG_SHA@" not in shell
subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
command = "/bin/sh -c " + shlex.quote(shell)
p = app / "index.html"
html = p.read_text()
needle = "'__BUNDLED_UPGRADE_COMMAND__'"
assert html.count(needle) == 1
p.write_text(html.replace(needle, json.dumps(command, ensure_ascii=True)))
