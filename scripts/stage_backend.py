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
for path in (pathlib.Path("controller.sh"), dist / "catalog-tool", dist / "catalog-tool-armv7", dist / "xray-arm64", dist / "xray-armv7", dist / "aether-arm64", dist / "aether-armv7", dist / "hev-arm64", dist / "hev-armv7", dist / "seed.json"):
    shutil.copyfile(path, dst / path.name)
if (dist / "XRAY-LICENSE.txt").is_file(): shutil.copyfile(dist / "XRAY-LICENSE.txt", dst / "XRAY-LICENSE.txt")
for notice in pathlib.Path("licenses-tv").glob("*.txt"):
    shutil.copyfile(notice, dst / notice.name)
def digest(name):
    return hashlib.sha256((dst / name).read_bytes()).hexdigest()
sizes = json.loads((dist / "setup-sizes.json").read_text())
def kib(n):
    # Round each file to a 4 KiB allocation unit.
    return ((n + 4095) // 4096) * 4
def space_values(arch, helper):
    s = sizes[arch]
    base = kib((dst / "controller.sh").stat().st_size) + kib((dst / helper).stat().st_size) + kib((dst / "seed.json").stat().st_size)
    xz, x = kib(s["xray.zip"]["archive"]), kib(s["xray.zip"]["installed"])
    az, a = kib(s["aether.tar.gz"]["archive"]), kib(s["aether.tar.gz"]["installed"])
    h = kib(s["hev"]["installed"])
    peak = base + max(xz+x, x+az+a, x+a+h)
    need = peak + 36*1024
    print(f"{arch}: installed {(base+x+a+h)/1024:.2f} MiB; peak {peak/1024:.2f} MiB; required {((need+1023)//1024)} MiB (includes 32 MiB reserve and 4 MiB margin)")
    return " ".join(map(str,(base,xz,x,az,a,h)))
space64=space_values("arm64","catalog-tool")
space32=space_values("armv7","catalog-tool-armv7")
def pinned_script(path):
    shell = pathlib.Path(path).read_text()
    shell = shell.replace("@CONTROLLER_SHA@", digest("controller.sh")).replace("@CATALOG_SHA@", digest("catalog-tool"))
    shell = shell.replace("@CATALOG_ARM_SHA@", digest("catalog-tool-armv7"))
    shell = shell.replace("@XRAY_ARM64_SHA@", digest("xray-arm64")).replace("@XRAY_ARMV7_SHA@", digest("xray-armv7"))
    for core in ("aether", "hev"):
        for arch in ("arm64", "armv7"):
            shell = shell.replace("@"+core.upper()+"_"+arch.upper()+"_SHA@", digest(core+"-"+arch))
    shell = shell.replace("@SEED_SHA@", digest("seed.json"))
    shell = shell.replace("@SPACE_ARM64@", space64).replace("@SPACE_ARMV7@", space32)
    assert "@SPACE_ARM64@" not in shell and "@SPACE_ARMV7@" not in shell
    assert "@CATALOG_ARM_SHA@" not in shell
    assert "@CONTROLLER_SHA@" not in shell and "@CATALOG_SHA@" not in shell
    subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
    return shell

def shell_command(shell, arg=""):
    subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
    return "/bin/sh -c " + shlex.quote(shell) + (" sh " + shlex.quote(arg) if arg else "")

upgrade = pinned_script("scripts/upgrade_bundled.sh")
# Homebrew's exec service reports nonzero exit as a generic command failure
# (often echoing the whole embedded script). Return a bounded status instead.
upgrade_command = "RESULT=$(" + shell_command(upgrade) + " 2>&1); RC=$?\n"
upgrade_command += "if [ \"$RC\" = 0 ] && [ \"$RESULT\" = UPGRADE_OK ]; then printf '%s\\n' UPGRADE_OK; else\n"
upgrade_command += "ERR=$(printf '%s\\n' \"$RESULT\" | grep '^ERROR: ' | tail -n 1 | head -c 240)\n"
upgrade_command += "printf '%s\\n' \"${ERR:-ERROR: upgrade failed (exit $RC)}\"; fi\n"
setup = pinned_script("scripts/setup_bundled.sh")
preflight, worker = setup.split("# DETACHED WORKER\n", 1)
header = preflight.split("# PREFLIGHT\n", 1)[0]
# Lock acquired by the synchronous preflight; detached worker owns cleanup.
# No external file is executed or sourced as a root shell script.
launch = preflight + "\nprintf '%s\\n' 'INSTALLING CHECK' > \"$RUN/state\"\n"
launch += "nohup " + shell_command(header + worker) + " </dev/null >/dev/null 2>&1 &\n"
launch += "printf '%s\\n' 'INSTALLING CHECK'\n"
probe = pathlib.Path("scripts/setup_probe.sh").read_text()
# Use exactly the fixed, checksum-pinned shell bodies already generated
# for emergency Homebrew execution. No script is supplied by the UI.
service = pathlib.Path("service/com.novatunnel.tv.service")
for name, shell in (("setup_launch.sh", launch), ("upgrade_fixed.sh", upgrade_command), ("setup_probe.sh", probe)):
    subprocess.run(["sh", "-n"], input=shell, text=True, check=True)
    (service / name).write_text(shell)
commands = {
    "__BUNDLED_UPGRADE_COMMAND__": shell_command(upgrade_command),
    "__BUNDLED_SETUP_COMMAND__": shell_command(launch),
    "__CATALOG_COMMAND__": shell_command(probe, "catalog"),
    "__STATUS_COMMAND__": shell_command(probe, "status"),
    "__SNAPSHOT_COMMAND__": shell_command(probe, "snapshot"),
    "__STOP_COMMAND__": shell_command(probe, "stop"),
}
p = app / "index.html"
html = p.read_text()
for token, command in commands.items():
    needle = "'" + token + "'"
    assert html.count(needle) == 1, token
    html = html.replace(needle, json.dumps(command, ensure_ascii=True))
p.write_text(html)
