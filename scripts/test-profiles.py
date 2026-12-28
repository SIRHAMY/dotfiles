"""Test profile selection and real Stow links in disposable homes. No installs."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
atomic = "fedora-atomic-sway-workstation"
remote = "linux-remote"
mac = "mac-workstation"


def just(env, *args, reject=False):
    result = subprocess.run(
        ["just", *args], cwd=root, env=env, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert (result.returncode != 0) == reject, (args, result.stdout)
    return result.stdout


def check_links(home, profile):
    links = [path for path in home.rglob("*") if path.is_symlink()]
    for path in links:
        assert path.is_file(), f"Broken link: {path}"
    for name, profiles in {
        ".config/zsh/.zshrc": {atomic, remote, mac},
        ".config/ghostty/config": {atomic, mac},
        ".config/zed/settings.json": {atomic, mac},
        ".ssh/config": {remote, mac},
        ".config/sway/config.d/60-keyboard.conf": {atomic},
        ".config/sway/wallpaper.png": {atomic},
        ".config/rofi/config.rasi": {atomic},
        ".config/dunst/dunstrc": {atomic},
        ".local/bin/zellij-sessionizer": {atomic},
        ".local/bin/oc": {remote},
        ".config/systemd/user/opencode-web.service": {remote},
        ".bashrc.d/90-exec-zsh": {remote},
        ".config/aerospace/aerospace.toml": {mac},
        ".config/sketchybar/sketchybarrc": {mac},
    }.items():
        assert (home / name).is_symlink() == (profile in profiles), (profile, name)
    return len(links)


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    # Only simulate OS selection. Just, Bash, Git and GNU Stow run normally.
    uname = base / "uname"
    uname.write_text('#!/bin/sh\nif [ "$1" = -s ]; then echo "$TEST_OS"; else /usr/bin/uname "$@"; fi\n')
    uname.chmod(0o755)
    for profile in (atomic, remote, mac):
        home = base / profile
        home.mkdir()
        env = dict(os.environ, HOME=str(home), XDG_RUNTIME_DIR=tmp,
                   PATH=tmp + os.pathsep + os.environ["PATH"],
                   TEST_OS="Darwin" if profile == mac else "Linux",
                   DOTFILES_PROFILE=profile)
        error = just(env, "plan", "profile=linux-workstation", reject=True)
        assert "not valid for OS" in error, error
        just(dict(env, DOTFILES_PROFILE="linux-workstation"), "plan", reject=True)
        just(env, "plan", "profile=" + (atomic if profile == mac else mac), reject=True)
        just(env, "plan")
        assert not list(home.rglob("*")), "plan must leave the home untouched"
        just(dict(env, DOTFILES_PROFILE="invalid"), "all", "profile=" + profile)
        count = check_links(home, profile)
        just(env, "restow")
        assert check_links(home, profile) == count
        just(env, "unstow-all")
        assert not any(p.is_symlink() for p in home.rglob("*"))
        print(f"{profile}: {count} links created, restowed and removed")
