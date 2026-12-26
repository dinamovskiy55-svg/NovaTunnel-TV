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
for path in (pathlib.Path("controller.sh"), dist / "catalog-tool", dist / "catalog-tool-armv7"):
    shutil.copyfile(path, dst / path.name)
def digest(name):
    return hashlib.sha256((dst / name).read_bytes()).hexdigest()
def pinned_script(path):
    shell = pathlib.Path(path).read_text()
    shell = shell.replace("@CONTROLLER_SHA@", digest("controller.sh")).replace("@CATALOG_SHA@", digest("catalog-tool"))
    shell = shell.replace("@CATALOG_ARM_SHA@", digest("catalog-tool-armv7"))
    assert "@CATALOG_ARM_SHA@" not in shell
    assert "@CONTROLLER_SHA@" not in shell and "@CATALOG_SHA@" not in shell
    subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
    return shell

def shell_command(shell, arg=""):
    subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
    return "/bin/sh -c " + shlex.quote(shell) + (" sh " + shlex.quote(arg) if arg else "")

upgrade = pinned_script("scripts/upgrade_bundled.sh")
setup = pinned_script("scripts/setup_bundled.sh")
preflight, worker = setup.split("# DETACHED WORKER\n", 1)
header = preflight.split("# PREFLIGHT\n", 1)[0]
# Lock acquired by the synchronous preflight; detached worker owns cleanup.
# No external file is executed or sourced as a root shell script.
launch = preflight + "\nprintf '%s\\n' 'INSTALLING CHECK' > \"$RUN/state\"\n"
launch += "nohup " + shell_command(header + worker) + " </dev/null >/dev/null 2>&1 &\n"
launch += "printf '%s\\n' 'INSTALLING CHECK'\n"
probe = pathlib.Path("scripts/setup_probe.sh").read_text()
commands = {
    "__BUNDLED_UPGRADE_COMMAND__": shell_command(upgrade),
    "__BUNDLED_SETUP_COMMAND__": shell_command(launch),
    "__CATALOG_COMMAND__": shell_command(probe, "catalog"),
    "__STATUS_COMMAND__": shell_command(probe, "status"),
}
p = app / "index.html"
html = p.read_text()
for token, command in commands.items():
    needle = "'" + token + "'"
    assert html.count(needle) == 1, token
    html = html.replace(needle, json.dumps(command, ensure_ascii=True))
p.write_text(html)
