"""Regression test for repairing existing AppImage desktop integration."""
import os
import re
import subprocess
import tempfile
from pathlib import Path

installer = Path(__file__).with_name("install-atomic-appimages.sh")
versions = dict(re.findall(r"^(ghostty|handy)_version=(\S+)$", installer.read_text(), re.M))

with tempfile.TemporaryDirectory() as temporary_home:
    home = Path(temporary_home)
    local_bin = home / ".local/bin"
    local_bin.mkdir(parents=True)

    # Arrange: simulate extracted AppImages and already-installed launchers.
    for app, desktop in [("ghostty", "com.mitchellh.ghostty.desktop"), ("handy", "Handy.desktop")]:
        app_dir = home / f".local/opt/{app}-{versions[app]}"
        app_dir.mkdir(parents=True)
        for executable in [app_dir / "AppRun", local_bin / app]:
            executable.write_text("#!/bin/sh\nexit 0\n")
            executable.chmod(0o755)
        (app_dir / ".DirIcon").touch()
        (app_dir / desktop).write_text(f"[Desktop Entry]\nExec={app}\nTryExec={app}\n")
        if app == "ghostty":
            for entry in ["g/ghostty", "x/xterm-ghostty"]:
                terminfo = app_dir / "share/terminfo" / entry
                terminfo.parent.mkdir(parents=True, exist_ok=True)
                terminfo.touch()

    # A later launcher symlink must never redirect a repair into another file.
    foreign = home / "other-program"
    foreign.write_text("keep this file")
    foreign.chmod(0o600)
    (local_bin / "ghostty").unlink()
    (local_bin / "ghostty").symlink_to(foreign)
    applications = home / ".local/share/applications"
    applications.mkdir(parents=True)
    (applications / "Handy.desktop").symlink_to(foreign)
    override = home / ".config/systemd/user/app-Handy@autostart.service.d/10-appimage.conf"
    override.parent.mkdir(parents=True)
    override.symlink_to(foreign)

    # Act: rerun with the restricted PATH used by the graphical session.
    env = {
        **os.environ,
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_DATA_HOME": str(home / ".local/share"),
        "PATH": "/usr/local/bin:/usr/bin",
    }
    for _ in range(2):
        subprocess.run(["bash", str(installer)], check=True, env=env)
        assert foreign.read_text() == "keep this file"
        assert foreign.stat().st_mode & 0o777 == 0o600
        assert not (local_bin / "ghostty").is_symlink()
        assert os.access(local_bin / "ghostty", os.X_OK)

    # Assert: desktop launches and generated login service use the wrappers.
    for app, desktop in [("ghostty", "com.mitchellh.ghostty.desktop"), ("handy", "Handy.desktop")]:
        entry = (applications / desktop).read_text()
        assert f'Exec="{local_bin / app}"\n' in entry, entry
        assert f"TryExec={local_bin / app}\n" in entry, entry
    assert override.read_text() == "[Service]\nExecStart=\nExecStart=%h/.local/bin/handy\n"

    # A rollback can remove Zsh while leaving Ghostty's user config in place.
    ghostty = local_bin / "ghostty"
    app_run = home / f".local/opt/ghostty-{versions['ghostty']}/AppRun"
    app_run.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
    (local_bin / "bash").symlink_to("/bin/bash")
    env["PATH"] = str(local_bin)

    def launch(*args: str) -> list[str]:
        return subprocess.check_output([ghostty, *args], env=env, text=True).splitlines()

    assert launch("--gtk-single-instance=true") == ["--command=/bin/bash", "--gtk-single-instance=true"]
    assert launch("+version") == ["+version"]
    zsh = local_bin / "zsh"
    zsh.touch()
    assert launch() == ["--command=/bin/bash"]
    zsh.chmod(0o755)
    assert launch("--gtk-single-instance=true") == ["--gtk-single-instance=true"]

print("AppImage desktop integration regression test passed")
