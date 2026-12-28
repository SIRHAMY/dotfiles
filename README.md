# dotfiles

Personal development settings managed with [GNU Stow](https://www.gnu.org/software/stow/) and `just`.

| Profile | Environment | Setup guide |
| --- | --- | --- |
| `fedora-atomic-sway-workstation` | Fedora Sway Atomic desktops and laptops | [Atomic setup](#fedora-sway-atomic-workstation) |
| `linux-remote` | Headless development with apt or dnf | [Remote setup](#15-remote-profile) |
| `mac-workstation` | macOS with Homebrew, AeroSpace, and SketchyBar | [Mac setup](#8-macos-setup) |

**This repo is for public configs only.** No secrets, API keys, or private tooling.

See [Architecture](ARCHITECTURE.md) for machine requirements, configuration ownership, integration decisions, and known gaps.

## 1. What this repo is

Every profile links settings from `packages/common/` and its OS bucket. Atomic builds on Fedora’s stock Sway session. It checks host prerequisites and installs selected user applications. The remote and Mac profiles install their own dependencies.

## 2. The three-rule taxonomy

1. **Package split.** Every stow package lives under exactly one of `packages/{common,linux,macos}/<pkg>/`. Profiles select shared packages and add only packages for their OS.
2. **`conf.d/` loader pattern.** Shared-but-divergent apps (today: zsh; scaffolded for tmux) ship a loader in the common package that sources a lexicographic glob of `conf.d/*` snippets, then `conf.d/os.<key>/*` snippets where `<key>` is `uname -s` lowercased (`linux` or `darwin`).
3. **Filesystem-based OS branching.** OS branches live in filenames and directory paths, not in `case $OSTYPE` / `if [[ Darwin ]]` inside config bodies. The loader's one-line dispatch is the only OS conditional in any config file.

## 3. Loader Contract — 5 rules

The load-bearing invariant of the architecture:

1. **Directory-guard ownership.** Each shared target directory (`~/.config/zsh/conf.d/`, `~/.local/bin/`) is owned by a `.gitkeep` inside the common package. OS-specific packages must not also place a `.gitkeep` in the same directory.
2. **OS-specific contents live under `conf.d/os.<key>/`.** OS packages must only add files under `conf.d/os.<key>/`. Never add files directly to `conf.d/`. Never add an `os.darwin/` dir from a Linux package or vice versa. To override a common snippet, use the same numeric prefix in an OS-specific snippet — OS-specific is sourced after common, last-write wins.
3. **Key-to-bucket match.** `linux` bucket uses `os.linux/`; `macos` bucket uses `os.darwin/`. Bucket names match directory names; keys match `uname -s` normalized.
4. **No `exit` / `return N` at snippet top level.** Snippets are `source`d. An `exit 1` kills the login shell. Use guarded conditionals (`[ -r "$f" ] && source "$f"`).
5. **Fail-safe loader.** A missing `conf.d/os.<key>/` directory is tolerated. A syntax error in a snippet prints to stderr and the loader moves on. A broken snippet must never abort zsh startup.

`just check-conflicts` enforces Rule 1 by walking the package tree directly. Rules 2–4 are author discipline.

## 4. Concrete `conf.d` example

```
~/.config/zsh/                                         (stowed)
├── .zshrc                                             ← loader (common/zsh)
├── .zshenv                                            ← from zsh-macos or zsh-remote
└── conf.d/
    ├── .gitkeep                                       ← dir-guard, owned by common/zsh
    ├── 10-shell.zsh                                   ← common
    ├── 20-prompt.zsh                                  ← common
    ├── 30-path.zsh                                    ← common
    ├── 40-functions.zsh                               ← common
    ├── 50-aliases.zsh                                 ← common
    ├── os.linux/                                      ← linux-remote
    │   ├── 10-plugins.zsh                             ← /usr/share/zsh-* sources
    │   ├── 20-aliases.zsh                             ← alias vim='vimx'
    │   └── 30-paths.zsh                               ← cargo + opencode
    └── os.darwin/                                     ← only on Mac
        ├── 10-brew.zsh                                ← $HOMEBREW_PREFIX plugin sources
        └── 20-aliases.zsh                             ← alias ls='ls -G'
```

The loader (excerpt from `packages/common/zsh/.config/zsh/.zshrc`):

```sh
case "$OSTYPE" in darwin*) os_key=darwin ;; linux*) os_key=linux ;; *) os_key="$(uname -s | tr '[:upper:]' '[:lower:]')" ;; esac
ZDOTCONFD="${ZDOTDIR:-$HOME/.config/zsh}/conf.d"
setopt null_glob
for f in "$ZDOTCONFD"/*.zsh "$ZDOTCONFD/os.$os_key"/*.zsh; do
  [ -r "$f" ] || continue
  source "$f"
done
unsetopt null_glob
```

## 5. How to add an OS-specific snippet

Scenario: an `fnm` PATH export on Mac only.

1. Create `packages/macos/zsh-macos/.config/zsh/conf.d/os.darwin/40-fnm.zsh` with the `export PATH=...` line.
2. `git add && git commit && git push`.
3. On the Mac, `git pull`. Two cases:
   - **File added to an already-stowed `os.darwin/` dir:** the symlink already points into the package tree, so the new file is visible immediately. No stow needed.
   - **First file in a newly-created `os.<key>/` subdirectory:** run `just restow` once to re-link the package and pick up the new subdir.
4. Open a new shell — the snippet is sourced.

Rule of thumb: if in doubt, `just restow` — it's idempotent and cheap.

## 6. How to add a new top-level package

Scenario: add `starship` as a common package.

1. `mkdir -p packages/common/starship/.config/starship` and create files mirroring the target paths under `~`.
2. Add `starship` to the `packages_common` list in `justfile`.
3. `just plan` to verify no conflicts.
4. `git commit && just restow` (or `just setup` for the full pass).

For an OS-specific package (e.g. `tmux-macos` on first divergence): create under `packages/macos/`, register in `packages_macos_workstation`, and if it contributes to a shared directory drop a `.gitkeep` in the common owner per Rule 1.

**Note on `--no-folding`:** every stow invocation in `justfile` passes `--no-folding`. Stow's tree-folding will collapse single-package directories into one symlink, which breaks cross-bucket sharing of directories like `~/.config/zsh/`. `.gitkeep` placeholders alone are insufficient when packages live under different `-d` (stow-dir) values, so the helpers (`_stow-bucket`, `_stow-bucket-flag`, `_plan-bucket`) all force `--no-folding`.

## 7. Per-OS install instructions

Pass `profile=<name>` to the profile-aware recipes or export `DOTFILES_PROFILE` for the current machine. The argument takes precedence. Without either, Just lists the valid choices for the current OS. Use `just plan` to preview links before setup.

### Fedora Sway Atomic workstation

Boot and update stock Fedora Sway Atomic first. Check the touchpad and suspend before applying personal settings. Install the bootstrap tools on the host if they are missing, then reboot into the updated deployment.

```sh
rpm-ostree install --allow-inactive git just stow zsh fzf jq ibm-plex-sans-fonts ibm-plex-mono-fonts
```

**After a rollback or recovery**, run the standalone check from an existing checkout. It works even if Just is missing.

```sh
cd ~/code/dotfiles
bash scripts/atomic-prerequisites.sh
```

The check reports missing commands and font packages and prints a targeted repair command. To stage only the missing packages, run `bash scripts/atomic-prerequisites.sh --install`. Reboot into the new deployment, then repeat the check. A live install only verifies the current session. A staged deployment can still fail to finalize or be skipped at boot.

`just check-atomic-sway-prerequisites` runs the same check. Atomic setup stops before linking files if a prerequisite is missing. The project launcher uses fzf, and the Zellij tab switcher uses fzf and jq. Zellij itself remains a separate install.

**Keep Bash as the account login shell on Atomic.** Finding Zsh in the current session does not guarantee it exists in the next deployment. An account pointing to a missing shell can lose both graphical and console login. Atomic setup leaves the account unchanged. Ghostty uses Zsh, and the managed AppImage launcher falls back to Bash if Zsh is missing.

For an existing machine, check `getent passwd "$USER" | cut -d: -f7`. If it ends in `/zsh`, run `chsh -s /bin/bash` once and verify the result before logging out. Keep Zsh installed for Ghostty and Zellij. From the updated checkout, run `just install-atomic-appimages` to refresh existing managed launchers. If Just is unavailable, run `bash scripts/install-atomic-appimages.sh` directly.

Clone the repository if needed. For a private AI checkout, install GitHub CLI and configure HTTPS credentials in the machine-local Git config before setup. This keeps `~/.gitconfig` available for Stow. To defer the private checkout, skip the authentication block and export `DOTFILES_SKIP_AI_DOTFILES=1`.

```bash
(
  export GIT_CONFIG_GLOBAL="${XDG_CONFIG_HOME:-$HOME/.config}/git/config"
  mkdir -p "$(dirname "$GIT_CONFIG_GLOBAL")"
  gh auth login --git-protocol https
  gh auth setup-git
)
```

Install Zellij separately to use the project launcher. It searches both `~/Code` and `~/code`, preferring `~/Code` for matching names. Preview and link the workstation settings.

```sh
git clone https://github.com/SIRHAMY/dotfiles.git ~/code/dotfiles
cd ~/code/dotfiles
just plan profile=fedora-atomic-sway-workstation
just setup profile=fedora-atomic-sway-workstation
```

**What setup manages**

- Fedora provides the Sway session, base configuration, display controls, media keys, and idle behavior. The `sway-atomic` package adds personal shortcuts, natural scrolling, tap-to-click, keyboard remapping, disabled touchscreen input, and the window theme and wallpaper. Keep monitor layouts in a machine-local drop-in.
- The profile configures Zsh, tmux, Zellij, Neovim, Yazi, Git, Ghostty, Zed, Waybar, Rofi, Dunst, and swaylock. It also links the project launcher and Zellij tab switcher. Waybar uses Fedora’s power profile service. Use the NetworkManager tray applet to select Wi-Fi.
- Setup selects dark mode, sets the Chrome Flatpak as default if installed, and installs cliphist. Super+Enter opens Ghostty with Foot as a fallback.
- Ghostty and Handy use checksum-pinned AppImages from the [Ghostty community distribution](https://ghostty.org/docs/install/binary#universal-appimage) and [Handy releases](https://github.com/cjpais/Handy/releases). Run `just install-atomic-appimages` to refresh launchers, desktop entries, and Handy’s autostart override. It reuses extracted apps in `~/.local/opt`. Remove the corresponding launcher under `~/.local/bin` before installing a newer pinned version. Install other apps separately.
- Setup clones or updates the private AI dotfiles in `~/code/ai-dotfiles` and links them. To sync them independently after signing in, run the following command.

```sh
just setup-ai-dotfiles profile=fedora-atomic-sway-workstation
```

To remove this checkout’s links, run `just unstow-all profile=fedora-atomic-sway-workstation` from the same checkout. AI links, installed apps, browser preferences, and appearance persist independently.

### Zed settings

Install [Zed](https://zed.dev/download) separately. The workstation profiles link `packages/common/zed/.config/zed/settings.json` into `~/.config/zed/settings.json`. It enables Vim mode and preserves the shared theme and autosave preferences.

To link only Zed on an existing Linux or macOS machine:

```sh
cd ~/code/dotfiles  # or your Mac checkout
git pull --ff-only
mkdir -p ~/.config/zed
if [ -f ~/.config/zed/settings.json ] && [ ! -L ~/.config/zed/settings.json ]; then
  mv ~/.config/zed/settings.json ~/.config/zed/settings.json.pre-stow.$(date +%Y%m%d-%H%M%S).bak
fi
stow --no-folding -d packages/common -t ~ zed
```

Edit settings through Zed or the repo file; the symlink keeps them together. Commit and push preference changes, then pull on other machines. Restart Zed if it does not pick up a pulled change. Zed credentials, sessions, and caches stay machine-local. Keep credentials and machine-specific paths out of this shared settings file.

### Testing profile changes

On Linux with Python 3, Git, Just, and GNU Stow, run `python3 scripts/test-profiles.py`. It tests selection, linking, restowing, and unlinking in temporary homes, simulating OS selection for macOS. It does not install applications.

## 8. macOS setup

Install [Homebrew](https://brew.sh), then run the following commands.

```sh
brew install just stow git
git clone git@github.com:SIRHAMY/dotfiles.git ~/Code/dotfiles
cd ~/Code/dotfiles
just plan profile=mac-workstation
just setup profile=mac-workstation
```

Setup installs the CLI tools, Ghostty, AeroSpace, SketchyBar, and the pinned OpenCode version.

After `just setup` finishes, three manual one-time steps:

1. **Caps Lock → Escape.** System Settings → Keyboard → Keyboard Shortcuts → Modifier Keys → set Caps Lock to Escape. Mac handles this natively; no Karabiner needed.
2. **AeroSpace Accessibility permission.** Launch AeroSpace (`open -a AeroSpace`). When prompted, grant Accessibility permission in System Settings → Privacy & Security → Accessibility. Then `aerospace reload-config`.
3. **Hide the macOS menu bar (so SketchyBar can own the top strip).** System Settings → Control Center → "Automatically hide and show the menu bar" → set to **Always**. Otherwise SketchyBar's bar and the macOS menu bar stack on top of each other. Hiding the menu bar also hides the AeroSpace menu-extra workspace indicator, which is the intended outcome — SketchyBar replaces it.
4. **Shell PATH handled automatically.** `packages/macos/zsh-macos/.config/zsh/.zshenv` evals `brew shellenv` and adds `~/.opencode/bin` on every zsh invocation (login or not), so new tmux/zellij panes get Homebrew and official OpenCode binaries on `PATH` without `.zprofile`-only weirdness.

**MDM fallback (managed work Mac).** If brew or cask installs are blocked by MDM, you can still stow the common configs by hand, skipping `install-deps`:

```sh
stow --no-folding -d packages/common -t ~ $(ls packages/common)
```

You will be missing the brew formulae (zsh plugins, fzf, etc.) and the casks (Ghostty, AeroSpace), but the configs themselves will link. File a ticket with IT for the missing pieces.

If SketchyBar specifically is blocked (tap install denied), skip step 3 above and leave the macOS menu bar visible — AeroSpace's built-in menu-extra workspace indicator is the fallback. The `exec-on-workspace-change` hook in `aerospace.toml` is guarded with `command -v sketchybar`, so AeroSpace itself stays healthy without it.

## 9. Post-merge Mac validation workflow

Once the restructure is merged to `main`, fixing Mac-specific issues from any computer is a normal commit, not a migration:

1. **Discover** a Mac-specific issue (wrong cask name, an AeroSpace bind that fights a system shortcut, etc.).
2. **Edit from any computer** — the Fedora box, the Mac itself, or anywhere. Almost always a one-file edit: a cask name in `justfile`, a path in `packages/macos/zsh-macos/.config/zsh/conf.d/os.darwin/*.zsh`, a keybind in `packages/macos/aerospace/.config/aerospace/aerospace.toml`.
3. **Commit and push** to `main` (or a short-lived branch if you want review).
4. **Pull on the Mac** and re-run `just setup` — idempotent. For config-only changes, `git pull` alone may suffice; the stowed symlinks already point into the repo, so zsh/tmux/aerospace pick up changes on next reload (`tmux source ~/.tmux.conf`, `aerospace reload-config`, or open a new shell).
5. **No migration dance.** Just normal commits on `main`.

## 10. Updating an existing Fedora checkout

On Sway Atomic, keep the existing profile name. The wallpaper now lives in the Atomic package at the same linked path. Fedora starts Sway directly. After pulling this change, remove the obsolete launcher link only if it is dangling and points into this checkout.

```sh
cd ~/code/dotfiles
git pull --ff-only
link="$HOME/.local/bin/sway-launch"
if [ -L "$link" ] && [ ! -e "$link" ] &&
   [ "$(readlink -f "$link")" = "$(pwd -P)/packages/linux/bin-linux/.local/bin/sway-launch" ]; then
    unlink "$link"
fi
just check-atomic-sway-prerequisites
just plan profile=fedora-atomic-sway-workstation
```

If you previously used the retired conventional Fedora desktop profile, unstow it using the old checkout **before** upgrading. Its last supported revision is `5f2a9ad`. Remove the old `DOTFILES_PROFILE` export. Existing system packages, custom login sessions, and network routes are separate from Stow and remain under your control.

## 11. Reversibility

- `just unstow-all` removes every symlink stow placed in `~`. Three-bucket form: OS bucket unwinds first (so OS-specific dir guards clean up before the common owner), then common.
- Installed applications, system preferences, and permissions stay in place after unstowing.
- `just restow` runs `stow -R --no-folding` per bucket. Use after adding new files. Check for dangling links separately after removing files from a package.

## 12. Loader debugging

When a snippet errors:

- Errors print to stderr at shell start — read what zsh says.
- For stuck cases, start zsh with no rc files: `zsh -f`. This skips `.zshenv`, `.zshrc`, and the loader entirely.
- Move the offending snippet aside without deleting it: `mv 99-foo.zsh 99-foo.zsh.disabled`. The loader globs `*.zsh`, so `.disabled` is ignored. Check the old link and restart your shell.
- If `~/.zshenv` is broken, use `bash --noprofile --norc` while repairing it.

## 13. Hand-invocation note

`just` is the supported entry point. If you must run `stow` directly, you need both `-d packages/<bucket>` and `-t ~` (and `--no-folding` to match the justfile's behavior):

```sh
stow --no-folding -d packages/common -t ~ zsh
stow -D --no-folding -d packages/linux -t ~ sway-atomic     # unlink
```

`.stowrc` was deliberately removed — it used to hardcode `--target=/home/sirhamy`, which was non-portable. The `justfile` is now the single source of truth for stow invocation.

## 14. Cheatsheet

### Sway (Linux)

Fedora Sway Atomic swaps Left Ctrl and Left Alt. Right Ctrl and Right Alt keep their usual functions. Caps Lock sends Escape, and Shift+Caps Lock toggles Caps Lock.

| Action | Keys |
|--------|------|
| Focus direction | `Super+h/j/k/l` or `Super+Arrows` |
| Move container direction | `Super+Ctrl+h/j/k/l` or `Super+Ctrl+Arrows` |
| Move workspace to output | `Super+Shift+h/j/k/l` or `Super+Shift+Arrows` |
| Switch to workspace 1-10 | `Super+1-0` |
| Switch to workspace 11-20 | `Super+Shift+1-0` |
| Move container to workspace 1-10 | `Super+Ctrl+1-0` |
| Move container to workspace 11-20 | `Super+Ctrl+Shift+1-0` |
| Open project sessionizer | `Super+P` (see `packages/linux/bin-linux/.local/bin/zellij-sessionizer`) |
| Show scratchpad | Super + grave accent |
| Launch applications | `Super+Space` or `Super+D` |
| Clipboard history | `Super+V` |
| Toggle Handy transcription | `Super+A` |

### AeroSpace (macOS)

Mirrors the sway shape with `Alt` replacing `Super`. From `packages/macos/aerospace/.config/aerospace/aerospace.toml`:

| Action | Keys |
|--------|------|
| Focus left/down/up/right | `Cmd+Alt+h/j/k/l` |
| Move container left/down/up/right | `Alt+Ctrl+h/j/k/l` |
| Move workspace to prev/next monitor | `Alt+Shift+h` / `Alt+Shift+l` |
| Switch to workspace 1-10 | `Alt+1-0` |
| Switch to workspace 11-20 | `Alt+Shift+1-0` |
| Move container to workspace 1-10 | `Alt+Ctrl+1-0` |
| Move container to workspace 11-20 | `Alt+Ctrl+Shift+1-0` |
| Close window | `Alt+Shift+q` |
| Reload config | `Alt+Shift+c` |
| Fullscreen | `Alt+f` |
| Flatten + balance workspace tree | `Alt+Shift+r` |

Launcher and terminal-spawn binds are deliberately unset on Mac — use Spotlight (`Cmd+Space`) or Raycast until day-1 experience tells us what to bind.

### SketchyBar (macOS)

Per-monitor workspace pills, mirroring waybar's `sway/workspaces` with `all-outputs=false`. Each monitor's bar shows only its own non-empty workspaces; the focused workspace gets the green highlight. Config at `packages/macos/sketchybar/.config/sketchybar/`.

| Action | How |
|--------|-----|
| Click a pill | Switches to that workspace (calls `aerospace workspace N`) |
| Reload after editing config | `brew services restart sketchybar` or `sketchybar --reload` |
| Debug (see plugin stderr) | `pkill sketchybar && sketchybar` (foreground) |
| Inspect runtime state | `sketchybar --query bar` / `sketchybar --query space.1.1` |

Pills update on every `aerospace_workspace_change` (wired via `exec-on-workspace-change` in `aerospace.toml`) and on monitor hotplug (`display_change`).

### Zellij

| Action | Keys / Command |
|--------|----------------|
| Open project sessionizer | `Super+P` (Linux only) |
| Start with dev layout manually | `zellij -l dev` |
| Move focus left/down/up/right | `Alt+h/j/k/l` |
| Previous/next tab | `Alt+[` / `Alt+]` |

Pane mode (`Ctrl+p`), then:

| Action | Key |
|--------|-----|
| New pane (auto direction) | `n` |
| Split down (horizontal) | `d` |
| Split right (vertical) | `r` |
| Close pane | `x` |

### Debugging phantom windows

A workspace shows tiling slots for windows you can't see (app quit but the window record lingered, a hidden/minimized window AeroSpace still tracks, etc.). List what the WM thinks is there, then kill by ID.

**AeroSpace (macOS):**

```sh
aerospace list-windows --workspace focused          # current workspace
aerospace list-windows --workspace 3                # specific workspace
aerospace list-windows --all                        # everything, all workspaces
aerospace list-windows --all --format '%{window-id} %{app-name} %{window-title}'

aerospace close --window-id <ID>                    # ask the app to close it
kill <PID>                                          # if close is ignored; PID via `aerospace list-windows --format '%{window-id} %{app-pid} %{app-name}'`
```

If a window has no title and the app-name is unfamiliar, it's almost always the phantom. `aerospace reload-config` does *not* clear them — you have to close or kill.

**Sway (Linux):**

```sh
swaymsg -t get_tree | jq '.. | select(.type? == "con") | {id, name, app_id, pid, visible}'
swaymsg -t get_workspaces                            # workspace summary
swaymsg '[con_id=<ID>] kill'                         # kill the container
```

For a focused-workspace-only view: `swaymsg -t get_tree | jq '.. | select(.type? == "workspace" and .focused == true)'`.

### Neovim

| Action | Keys |
|--------|------|
| Toggle hidden files in explorer | `Shift+H` |
| Open file | `:e path/to/file` |
| Vertical split | `:vs` or `:vs path/to/file` |
| Navigate splits | `Ctrl+w h/j/k/l` |
| Fuzzy find buffers | `<leader>fb` |
| Next/prev buffer | `Tab` / `Shift+Tab` |
| Copy file path | `<leader>cp` |
| Copy file directory | `<leader>cd` |

## 15. Remote profile

Use this profile on a headless Linux host. It installs CLI dependencies and sets up the local OpenCode service. Install Git and Just before starting.

### Invocation

Three equivalent forms:

```sh
./bootstrap.sh                                  # defaults DOTFILES_PROFILE=linux-remote, then exec's just setup
just setup profile=linux-remote                 # explicit arg
DOTFILES_PROFILE=linux-remote just setup        # env var
```

`bootstrap.sh` is the one-line entrypoint for fresh remote envs (Ona, Codespaces, plain SSH boxes). It only sets `DOTFILES_PROFILE` if unset — it does not clobber a pre-existing value — then exec's `just setup`. It does not auto-install `just`; if `just` is missing it fails loud with the canonical install command (`https://just.systems/install.sh`).

Before invoking `just setup`, `bootstrap.sh` runs `check-conflicts` and **auto-backs-up** any pre-existing files that would collide with stow (e.g., the `~/.bashrc` / `~/.zshenv` that base images often ship). Originals move to `*.pre-stow.<timestamp>.bak`; nothing is deleted. This makes the unattended path on remote dev envs work out of the box. If you need to disable this, run `just setup` directly instead of `./bootstrap.sh`.

### Remote shell default

`linux-remote` tries to set the user's login shell to zsh with `sudo usermod --shell "$(command -v zsh)" "$USER"` when the remote container allows passwordless sudo. Remote dev images sometimes keep `/etc/passwd` or login-shell changes outside user control, so the profile also stows a small `~/.bashrc.d/90-exec-zsh` fallback shim. For interactive TTY bash sessions, it exports `SHELL` to the resolved zsh path and `exec`s zsh. It also stows a remote-only `~/.bash_profile` that sources `~/.profile` first, then `~/.bashrc`, so login bash sessions reach the same shim. Noninteractive `bash -c` commands are left alone.

Use this when you need to stay in bash:

```sh
DOTFILES_KEEP_BASH=1 bash
```

Skip the login-shell mutation but still install the fallback shim with:

```sh
DOTFILES_SKIP_LOGIN_SHELL=1 just setup profile=linux-remote
```

### AI dotfiles

`linux-remote` also runs `just setup-ai-dotfiles` after the base CLI setup. It clones or updates the private AI config repo, then runs that repo's `just link` so home-level AI instructions, Claude config, and cross-harness skills are sourced from Git instead of copied by hand.

Defaults:

```sh
AI_DOTFILES_REPO=git@github.com:SIRHAMY/ai-dotfiles.git
AI_DOTFILES_DIR=$HOME/Code/ai-dotfiles
```

Re-running `just setup` (or `just setup-ai-dotfiles`) is the reconcile path on an existing machine: it re-runs ai-dotfiles' `just link`, which is idempotent and picks up any managed paths added there since this host was last linked. A machine linked before a new hook/command/config was added to ai-dotfiles won't have it — and the drift is silent (a wired hook just no-ops) — until setup runs again.

If the checkout exists and is clean, setup runs `git pull --ff-only`. If it has local changes, setup skips the pull and links the current checkout so local work is not overwritten. Useful overrides:

```sh
AI_DOTFILES_SKIP_UPDATE=1      # link current checkout without pulling
DOTFILES_SKIP_AI_DOTFILES=1    # skip AI dotfiles entirely
```

### EFS runtime state

`linux-remote` also runs `just setup-efs-state`. This is optional: if `EFS_MOUNT_POINT` is unset, missing, or not mounted, setup keeps using local runtime state and continues.

There are two supported modes. Set the `EFS_MOUNT_POINT` Ona secret to `/efs-home` for the recommended selective mode, which keeps home on local storage and shares only selected paths.

#### Mode A — share-everything (legacy)

```sh
EFS_MOUNT_POINT=/home/vscode
```

Ona mounts the EFS volume directly over `$HOME` and auto-syncs the prebuilt home into it on first boot (up to ~30 minutes). Everything in `$HOME` is then shared across all your Ona instances by default — shell history, dotfiles state, agent sessions, gitconfig, anything new tools drop under `$HOME` going forward.

`setup-efs-state` then creates exclude symlinks from `$HOME/<path>` to `/prebuilt-home/<path>` for paths that must NOT live on EFS. The exclude list:

```text
# Build/dependency caches — large, rebuildable, sometimes per-arch.
~/.cache, ~/.npm, ~/.yarn, ~/.pnpm-store, ~/.cargo, ~/.rustup, ~/go,
~/.gradle, ~/.m2, ~/.local/share/uv, ~/.local/share/virtualenvs

# IDE / language-server state — machine-specific, large.
~/.vscode-server, ~/.vscode-server-insiders, ~/.cursor-server

# Local daemon state — tied to the local Docker daemon.
~/.docker

# Long-lived static credentials — kept machine-local per security policy.
~/.aws, ~/.ssh, ~/.kube, ~/.config/gcloud

# Dotfiles checkouts — prebuilt clone wins over any EFS snapshot.
$DOTFILES_DIR (auto-detected), $AI_DOTFILES_DIR
```

Override the list with `DOTFILES_EFS_EXCLUDES=path1,path2,...` (replaces defaults) or extend it with `DOTFILES_EFS_EXTRA_EXCLUDES=path3,path4` (appends). Paths are relative to `$HOME`.

Mode A requires `/prebuilt-home` to exist (Ona provides this). On non-Ona hosts the script logs and exits.

#### Mode B — selective (recommended)

```sh
EFS_MOUNT_POINT=/efs-home
```

EFS is mounted at `/efs-home`, leaving `$HOME` on local storage. Setup creates EFS symlinks only for the paths listed below; manually configured links are left unchanged.

Runtime state — Claude projects, todos, and shell history:

```text
~/.claude.json       -> $EFS_MOUNT_POINT/state/claude/.claude.json
~/.claude/projects  -> $EFS_MOUNT_POINT/state/claude/projects
~/.claude/todos     -> $EFS_MOUNT_POINT/state/claude/todos
~/.zsh_history      -> $EFS_MOUNT_POINT/state/shell/zsh_history
```

Revocable per-user auth tokens — avoids re-login on every new instance:

```text
~/.claude/.credentials.json -> $EFS_MOUNT_POINT/state/claude/.credentials.json
~/.config/gh                -> $EFS_MOUNT_POINT/state/gh
~/.config/acli              -> $EFS_MOUNT_POINT/state/acli
```

Only enable the auth-token block when the EFS volume is dedicated to a single user. Long-lived static credentials (cloud access keys, service-account JSON, SSH private keys, kube configs that reach production) stay machine-local regardless.

Git-managed agent defaults stay owned by `ai-dotfiles` (`~/.claude/commands`, `~/.claude/skills`, `~/.claude/settings.json`, `~/.claude/statusline.sh`, `~/.agents/skills`). Codex configuration stays local and receives portable defaults from `ai-dotfiles`. See [configuration ownership](ARCHITECTURE.md#codex-configuration).

Mode B leaves all of `~/.codex` local, including config, authentication, rules, memories, history, sessions, caches, logs, and SQLite databases. Codex sessions and login state therefore do not automatically follow you to another machine. Existing Codex symlinks or a `CODEX_HOME`/`sqlite_home` override pointing to EFS require separate migration; setup does not remove links or move existing Codex data. Mode A still needs an explicit `.codex` exclusion. Other agents such as OpenCode should be added here only after confirming their state paths and separating source-controlled config from runtime state.

#### EFS guardrails (both modes)

- Keep source checkouts separate from shared mutable state. Skills, commands, settings, and top-level agent instructions come from `ai-dotfiles`; the effective Codex config stays local and receives Git-managed defaults. In Mode A, the dotfiles checkouts are auto-excluded.
- Keep long-lived static credentials out of EFS — cloud access keys, service-account JSON, SSH private keys, and kube configs that reach production stay machine-local or in Ona secrets. Revocable per-user OAuth tokens for dev tooling may be linked, but only when the EFS volume is dedicated to a single user.
- Do not share dependency caches or runtime databases unless there is a proven need. Keep package caches, plugin caches, logs, `node_modules`, virtualenvs, and SQLite/WAL files local. Mode A excludes a fixed list of common paths, not every cache or database; extend it for each integration.
- Add new agents conservatively: identify their config paths, runtime-state paths, auth paths, and cache paths first, then decide whether the state is worth preserving — and in Mode A, whether anything needs an exclude.

#### Useful overrides

```sh
DOTFILES_EFS_STATE_ROOT=/some/efs/path/state         # Mode B: override default state path
DOTFILES_EFS_EXCLUDES=path1,path2                    # Mode A: replace default exclude list
DOTFILES_EFS_EXTRA_EXCLUDES=path3,path4              # Mode A: append to default exclude list
DOTFILES_PREBUILT_HOME=/some/other/prebuilt-home     # Mode A: override exclude target root
DOTFILES_SKIP_EFS_STATE=1                            # skip the script entirely
DOTFILES_EFS_ALLOW_UNMOUNTED=1                       # local testing only
```

#### Rollback

Mode B — undo a selective link by removing the symlink and moving the stored state back from EFS:

```sh
rm ~/.claude/projects
mv "$EFS_MOUNT_POINT/state/claude/projects" ~/.claude/projects
```

Mode A — undo an exclude by removing the symlink to `/prebuilt-home/<path>` and either restoring a backup or letting the path repopulate from prebuilt:

```sh
rm ~/.cache
# either: cp -a /prebuilt-home/.cache ~/.cache
# or: restore the matching ~/.cache.pre-efs.<timestamp>.bak created at first run
```

If setup backed up a conflicting path during a mode switch, restore from the timestamped `.pre-efs.<timestamp>.bak`.

To disable all future EFS linking on a machine, unset `EFS_MOUNT_POINT` or run setup with:

```sh
DOTFILES_SKIP_EFS_STATE=1 just setup profile=linux-remote
```

#### Switching from Mode B to Mode A

Flipping `EFS_MOUNT_POINT` from `/efs-home` to `/home/vscode` reuses the same EFS volume but remounts it over `$HOME`. The previously selectively-linked state (Claude projects, zsh history, etc.) will appear under `~/state/...` on the new mount instead of at its natural home-dir location. One-time migration after first boot on the new mount:

```sh
# Move runtime state into natural home-dir locations.
for sub in claude shell gh acli; do
  [ -d ~/state/$sub ] && cp -an ~/state/$sub/. ~/  # adjust per layout
done
# Or, more conservatively, move specific paths:
mv ~/state/claude/projects ~/.claude/projects
mv ~/state/shell/zsh_history ~/.zsh_history
# ...etc, then `rm -rf ~/state` once verified.
```

After migration, `setup-efs-state` running in Mode A will detect the natural paths and leave them in place.

### Ona helpers

The zsh config ships two laptop-side helpers for Ona environments:

```sh
ona login                         # one-time, or whenever the CLI token expires
ona-ssh                           # pick a running environment, then SSH in
ona-up <repo-url|project-id>       # create an environment, then run ona-ssh
```

`ona-ssh` lists running environments with `ona environment list --running-only --format json`, shows name/branch/age/activity/id in `fzf`, then connects with `ona environment ssh`. By default it attaches to a remote zellij session named `main`, creating it with the `dev` layout when needed:

```sh
zellij -l dev attach main -c
```

`ona-up` creates uniquely named environments by default, using `<project>-YYYYMMDDTHHMMSS` so multiple environments do not all appear as `main`. The project segment is derived from the repo URL or project ID. Pass `--name` to keep full manual control:

```sh
ona-up https://github.com/owner/dotfiles.git       # dotfiles-20260429T153042
ona-up <project-id> --name investigation
```

For every mode, `ona-ssh` exports remote `SHELL` to zsh when zsh exists before launching the shell or multiplexer, so newly-created panes follow the zsh default even if Ona's login shell is still bash. It also forces remote `TERM=xterm-256color` and `COLORTERM=truecolor`. This avoids Ghostty's local `xterm-ghostty` terminfo leaking into remote boxes that do not know that terminal entry.

Plain Ghostty-over-SSH sessions get the same terminal fallback from the Linux zsh config: if `TERM=xterm-ghostty` reaches a remote without the Ghostty terminfo entry, zsh downgrades `TERM` to `xterm-256color` and keeps `COLORTERM=truecolor`.

Useful overrides:

```sh
ona-ssh --plain                   # SSH only, no remote multiplexer
ona-ssh <environment-id>           # skip the picker
ONA_SSH_SESSION=dotfiles ona-ssh   # use a different remote zellij session
ONA_SSH_LAYOUT=compact ona-ssh     # use a different layout for new sessions
ONA_SSH_TERM=xterm-ghostty ona-ssh # opt back into local TERM if remote terminfo supports it
```

### Resolution precedence

`profile=` arg > `$DOTFILES_PROFILE` > **fail loud** (no OS default).

The setup banner shows which profile was selected and how.

```
Setup: profile=linux-remote (resolved from $DOTFILES_PROFILE)
Setup: profile=fedora-atomic-sway-workstation (resolved from arg)
```

### What `linux-remote` includes

The remote profile links Zsh and its Linux and remote snippets, tmux, Zellij, Neovim, Yazi, Git, Bash, SSH, shared helpers, and OpenCode Web. It skips the desktop packages and leaves the system graphics and login session configuration alone.

### Supported package managers (remote)

`install-deps-linux-remote` detects `apt-get` and `dnf`. Anything else (apk, pacman, zypper, …) fails with:

```
Unsupported package manager. linux-remote v1 supports apt and dnf only. PRs welcome.
```

The package manager handles baseline CLI dependencies. Neovim is installed from the official release tarball into `~/.local/opt` with a `~/.local/bin/nvim` symlink so LazyVim is not pinned to stale distro packages.

### Recovering from a leaked `DOTFILES_PROFILE`

Check the banner if a shared shell file exports the wrong profile. Remove that export or override it for one run with an explicit argument.

```sh
unset DOTFILES_PROFILE
just plan profile=fedora-atomic-sway-workstation
```

Before changing profiles, run `just unstow-all profile=<old-profile>` from the checkout that owns the links. The next profile checks only the paths it manages.

## 16. OpenCode Web service (Linux)

Only `linux-remote` provisions the `systemd --user` service. It binds to `127.0.0.1:4096`. The `oc` command starts or reuses the service, checks its health, and attaches the TUI to the current working directory. The local Web UI and TUI share sessions.

### Prerequisites and security

Install these before using `oc`:

- `just setup` installs and verifies OpenCode v1.18.3 at `~/.opencode/bin/opencode` with its pinned official installer. It does not use Homebrew because that executable path conflicts with the service contract.
- `curl` and a working `systemd --user` manager are required by `oc` and OpenCode Web setup.
- `jq` is required only when setup must migrate an existing `~/.config/opencode/config.json`.

The service reads its Basic-auth password from the local-only `~/.config/opencode/server.env`. Setup generates a password if the file is absent and preserves an explicitly empty password. `oc` requires a regular user-owned file, and setup sets mode `0600`; neither prints the password. Do not add credentials to Git, shell history, terminal output, or a shared filesystem.

The public lower-precedence config disables OpenCode sharing and grants all OpenCode permissions. An attached agent can run commands as your Unix user and access inherited credentials. Use trusted agents and providers. Keep the generated password on shared hosts. Emptying it grants every local client access.

### Install and make persistent

```sh
just setup profile=linux-remote
```

Setup migrates existing configuration before linking the package, reloads the user manager, enables lingering, and starts the service. Lingering keeps the service available after logout. Restart an already running service after changing its environment.

If `~/.config/opencode/config.json` already exists as a regular file, setup validates it as JSON and creates a timestamped `.pre-opencode-web.<timestamp>.bak` backup. It moves that config to the higher-precedence `opencode.json` when no such file exists; otherwise it deep-merges the old `config.json` below the existing `opencode.json`, backing up both inputs. It never changes `opencode.jsonc`. Setup warns, without printing values, when either higher-precedence file defines `permission` or `share`, because that policy overrides the stowed defaults. Fix an invalid config or an unexpected higher-precedence policy before continuing.

### Normal worktree use

From the worktree where the agent should operate, run:

```sh
cd ~/Code/project
oc
```

Leaving the TUI detaches the client and keeps the server running. The Web UI is available at `http://127.0.0.1:4096` on the host. Keep the private credential out of notes and terminal output.

### Recovery, archives, and logs

Use these commands before changing configuration:

```sh
systemctl --user status opencode-web.service
journalctl --user -u opencode-web.service -e
journalctl --user -u opencode-web.service -f
systemctl --user restart opencode-web.service
```

A service restart does not intentionally discard OpenCode history. Run `oc` from the worktree and select the existing session in the TUI or Web UI. For a portable archive, use OpenCode's session export/import commands outside the public dotfiles checkout; `--sanitize` redacts sensitive transcript and file data, but review the archive before sharing it.

```sh
mkdir -p ~/Documents/opencode-archives
~/.opencode/bin/opencode session list
~/.opencode/bin/opencode export <session-id> --sanitize > ~/Documents/opencode-archives/<session-id>.json
~/.opencode/bin/opencode import ~/Documents/opencode-archives/<session-id>.json
```

### Verify the remote service

1. After remote setup, check `systemctl --user is-active opencode-web.service`. Run `oc` from a worktree, detach, and reconnect to the same session.
2. Check that the local Web UI sees the same session, then restart the service and verify that the session remains available.
