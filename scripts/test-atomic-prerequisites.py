"""Exercise recovery without allowing host installs. Requires Linux and bubblewrap."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
profile = "fedora-atomic-sway-workstation"
check = ["bash", "scripts/atomic-prerequisites.sh"]


def run(*args, status=0, **environment):
    result = subprocess.run(
        ["bwrap", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc",
         "--tmpfs", "/run", "--dir", "/run/ostree-booted", "--tmpfs", "/tmp",
         "--ro-bind", str(tools), "/tmp/tools", "--ro-bind", str(root), "/tmp/repo",
         "--chdir", "/tmp/repo", "--setenv", "PATH", "/tmp/tools", *args],
        env={**os.environ, "DOTFILES_PROFILE": profile, **environment},
        text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert result.returncode == status, result.stdout
    return result.stdout


with tempfile.TemporaryDirectory() as tmp:
    tools = Path(tmp)
    for name in ("bash", "sh", "cat", "cut", "dirname", "id", "uname", "jq"):
        (tools / name).symlink_to(shutil.which(name))
    for name in ("git", "zsh"):
        (tools / name).symlink_to("/usr/bin/true")
    for name, body in {
        "getent": 'echo "tester:x:1000:1000::/home/tester:/bin/bash"',
        "rpm": 'case "$2" in\n'
               '  fedora-release-identity-sway-atomic) test "${HOST:-atomic}" = atomic ;;\n'
               '  *) test "$2" = "${FONT:-}" || test "${FONTS:-}" = both ;;\n'
               'esac',
        "rpm-ostree": 'if [ "$1" = status ]; then echo "$DEPLOYMENT"; else echo "CALLED $*"; fi',
    }.items():
        stub = tools / name
        stub.write_text("#!/bin/sh\n" + body + "\n")
        stub.chmod(0o755)

    output = run(*check, "--install", status=1, HOST="other")
    assert "Fedora Sway Atomic host" in output and "CALLED" not in output, output

    # After rollback even Just may be absent. Checking must never install.
    missing = "just stow fzf ibm-plex-sans-fonts ibm-plex-mono-fonts"
    for args in [check, ["bash", "bootstrap.sh"]]:
        output = run(*args, status=1)
        assert "rpm-ostree install --allow-inactive " + missing in output, output
        assert "CALLED" not in output, output
    output = run(*check, "--install")
    assert "CALLED install --allow-inactive " + missing in output, output
    assert "Reboot" in output, output

    # Setup must stop before linking even if the original preflight would pass.
    (tools / "just").symlink_to(shutil.which("just"))
    (tools / "stow").symlink_to("/usr/bin/true")
    output = run("just", "setup", status=1, FONT="ibm-plex-sans-fonts")
    assert "rpm-ostree install --allow-inactive fzf ibm-plex-mono-fonts" in output, output
    assert "Stowing" not in output and "CALLED" not in output, output

    (tools / "fzf").symlink_to("/usr/bin/true")
    for state in ('{"booted":true,"live-replaced":"abc"}', '{"staged":true}', '{"booted":true}'):
        output = run(*check, "--install", FONTS="both", DEPLOYMENT='{"deployments":[' + state + ']}')
        assert "CALLED" not in output, output
        assert ("After reboot" in output) == (state != '{"booted":true}'), output

print("Atomic prerequisite checks passed")
