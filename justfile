os := `uname -s`

# Profile-aware package classification (WRK-002). Profile-aware recipes
# (`setup`, `all`, `check-conflicts`, `unstow-all`, `restow`, `plan`) all
# resolve a profile via `_profile-context` and pick from these vars.
packages_common_cli         := "zsh tmux zellij nvim yazi git bash bin ssh"
packages_common_workstation := "ghostty zed"
packages_common_atomic      := "zsh tmux zellij nvim yazi git ghostty zed bin"
packages_linux_atomic       := "sway-atomic swaylock waybar rofi dunst bin-linux"
packages_linux_workstation  := "zsh-linux bin-linux sway swaylock waybar mako wofi fontconfig environment.d opencode-web"
packages_linux_remote       := "zsh-linux zsh-remote bash-remote opencode-web"
packages_macos_workstation  := "zsh-macos aerospace sketchybar"

# Link everything for the resolved profile. Pre-flights conflicts (fails loud
# on any pre-existing non-symlink at a target path), then stows per bucket.
all profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    just check-conflicts profile="$profile"
    just _stow-bucket common $common_pkgs
    if [ -n "$os_pkgs" ]; then
      just _stow-bucket "$os_bucket" $os_pkgs
    fi
    if [ "$profile" = fedora-atomic-sway-workstation ]; then
      echo "Done. Portable workstation settings linked."
    else
      echo "Done. Run 'just reload' on Linux to reload sway/waybar."
    fi

# Unlink everything (reversibility — PRD NFR). OS bucket unwinds first so any
# OS-specific directory guards get cleaned up before the common owner.
unstow-all profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    if [ -n "$os_pkgs" ]; then
      just _unstow-bucket "$os_bucket" $os_pkgs
    fi
    just _unstow-bucket common $common_pkgs
    echo "Done. Packages unlinked. Per-OS system state (Caps->Esc etc.) not reverted."

# Restow — useful after deleting a snippet file to clean up dangling symlinks.
restow profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    just _stow-bucket-flag -R common $common_pkgs
    if [ -n "$os_pkgs" ]; then
      just _stow-bucket-flag -R "$os_bucket" $os_pkgs
    fi

# Dry-run plan for the resolved profile.
plan profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    just _plan-bucket common $common_pkgs
    if [ -n "$os_pkgs" ]; then
      just _plan-bucket "$os_bucket" $os_pkgs
    fi

# Pre-flight: walk the resolved profile's package list (no stow-output parsing).
# For every file a package would link to $HOME, if the target exists as a
# non-symlink or as a symlink pointing outside this repo, fail loudly listing
# all conflicts and a suggested remediation. This satisfies PRD Must-Have
# "Pre-existing dotfile handling — exit non-zero with a clear remediation
# message."
#
# Profile-aware (WRK-002 P4): walks only directories named in the resolved
# profile's package list, not every directory in the bucket. Avoids false-fail
# on stale workstation symlinks during a remote install.
#
# Not marked [private] so users can run `just check-conflicts profile=<name>`
# standalone for pre-migration auditing.
check-conflicts profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    repo_root="$(git rev-parse --show-toplevel)"
    pkg_paths=()
    for p in $common_pkgs; do pkg_paths+=("$repo_root/packages/common/$p"); done
    for p in $os_pkgs;     do pkg_paths+=("$repo_root/packages/$os_bucket/$p"); done
    conflicts=()
    for pkg in "${pkg_paths[@]}"; do
      [ -d "$pkg" ] || continue
      pkg="${pkg%/}/"           # ensure trailing slash for rel-path stripping
      # Walk every regular file and symlink under the package.
      while IFS= read -r -d '' src; do
        rel="${src#"$pkg"}"       # path relative to the package root
        abs="$HOME/$rel"          # where stow would link it
        if [ -L "$abs" ]; then
          # Existing symlink — OK iff it points into our repo.
          lnk="$(readlink "$abs")"
          case "$lnk" in
            "$repo_root"/*|./*|../*) : ;;   # ours (or relative to stow)
            /*) conflicts+=("$abs -> $lnk (foreign symlink)") ;;
            *)  : ;;
          esac
        elif [ -e "$abs" ]; then
          conflicts+=("$abs (non-symlink; would collide)")
        fi
      done < <(find "$pkg" -mindepth 1 \( -type f -o -type l \) -print0)
    done
    if [ "${#conflicts[@]}" -gt 0 ]; then
      echo "check-conflicts: pre-existing paths would collide with stow:" >&2
      printf '  %s\n' "${conflicts[@]}" >&2
      cat >&2 <<'EOF'

    To resolve: back up each conflicting file and rerun. For example:
      mv ~/.zshrc ~/.zshrc.pre-stow.bak
    Then: just setup profile=<your-profile>
    EOF
      exit 1
    fi

# Setup on a fresh machine (install deps + link everything) for the resolved
# profile. Echoes a loud banner so the resolved profile and its source are
# visible at the start of every run.
setup profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    ctx="$(just _profile-context "{{profile}}")"
    eval "$ctx"
    echo "Setup: profile=$profile (resolved from $source)"
    echo "Setting up for $(uname -s)..."
    just "$deps_recipe"
    case "$profile" in
        linux-workstation|linux-remote) just setup-opencode-web "$profile" migrate ;;
    esac
    just all profile="$profile"
    case "$profile" in
        fedora-atomic-sway-workstation)
            just configure-atomic-browser
            just configure-atomic-appearance
            just install-cliphist
            just install-atomic-appimages
            just setup-ai-dotfiles "$profile"
            ;;
        linux-workstation)
            just setup-opencode-web "$profile" provision
            just setup-sway-session
            ;;
        linux-remote)
            just setup-opencode-web "$profile" provision
            just setup-login-shell
            just setup-ai-dotfiles
            just setup-efs-state
            ;;
    esac

# Clone/update the private AI dotfiles checkout and link shared agent configs.
setup-ai-dotfiles profile="":
    #!/usr/bin/env bash
    set -euo pipefail
    profile="{{profile}}"
    profile="${profile#profile=}"
    if [ "$profile" = fedora-atomic-sway-workstation ]; then
      export AI_DOTFILES_DIR="${AI_DOTFILES_DIR:-$HOME/code/ai-dotfiles}"
      export AI_DOTFILES_REPO="${AI_DOTFILES_REPO:-https://github.com/SIRHAMY/ai-dotfiles.git}"
    fi
    ./scripts/setup-ai-dotfiles.sh

# Link selected mutable runtime state into Ona EFS when EFS_MOUNT_POINT is set.
setup-efs-state:
    ./scripts/setup-efs-state.sh

setup-opencode-web profile phase:
    bash ./scripts/setup-opencode-web.sh "{{profile}}" "{{phase}}"

# Update the login shell on conventional hosts. OSTree accounts stay unchanged.
setup-login-shell mode="noninteractive":
    bash ./scripts/setup-login-shell.sh "{{mode}}"

# Resolve+validate+derive profile dispatch context (WRK-002). Single source of
# truth used by every profile-aware recipe (setup, all, check-conflicts,
# unstow-all, restow, plan). Output contract: stdout is a series of `var=value`
# assignments, safe to `eval` into the caller's shell. Emitted values are
# alphanumeric+hyphen by construction (profile names, bucket names like
# `linux`/`macos`, recipe names like `install-deps-*`, lowercase package-name
# tokens), so `eval` is safe. Standalone-debuggable: `just _profile-context
# linux-remote` echoes the assignments without side effects.
#
# Resolution precedence: profile= arg > $DOTFILES_PROFILE > fail-loud. No OS
# default — if both are empty, exits 1 with the valid-profiles list for the
# current OS. OS:profile mismatch (e.g., mac-workstation on Linux) also exits 1.
#
# Caller pattern: capture-then-eval, NOT inline `eval "$(just _profile-context …)"`.
# Bash does not propagate failure from `$()` through `eval` even with
# inherit_errexit, so the inline form silently swallows the helper's exit-1.
# Recipes should do:
#     ctx="$(just _profile-context "{{profile}}")"
#     eval "$ctx"
# With `set -euo pipefail`, the assignment fails when the helper exits non-zero
# and the caller aborts before reaching eval. Helper's stderr (the error
# message) is already emitted at that point.
[private]
_profile-context profile="":
    #!/usr/bin/env bash
    set -euo pipefail

    os="$(uname -s)"
    case "$os" in
      Linux)  valid="linux-workstation linux-remote fedora-atomic-sway-workstation" ;;
      Darwin) valid="mac-workstation" ;;
      *)      echo "Unsupported OS: $os" >&2; exit 2 ;;
    esac

    # Resolve precedence: arg > env > fail-loud.
    # Normalize a leading "profile=" prefix so `just <recipe> profile=<name>`
    # (which just 1.x passes as the literal positional `profile=<name>`, not as
    # parameter binding) works the same as `just <recipe> <name>`.
    profile="{{profile}}"
    profile="${profile#profile=}"
    source=""
    if [ -n "$profile" ]; then
      source="arg"
    elif [ -n "${DOTFILES_PROFILE:-}" ]; then
      profile="$DOTFILES_PROFILE"
      source='$DOTFILES_PROFILE'
    else
      first="$(echo "$valid" | awk '{print $1}')"
      cat >&2 <<EOF
    No profile specified. Pass profile=<name> as an argument or export DOTFILES_PROFILE.

      just setup profile=$first
      DOTFILES_PROFILE=$first just setup

    Valid profiles for $os: $valid
    EOF
      exit 1
    fi

    # Validate against OS allowlist.
    case " $valid " in
      *" $profile "*) ;;
      *) echo "Profile '$profile' is not valid for OS $os. Valid profiles for $os: $valid" >&2; exit 1 ;;
    esac

    # Derive dispatch context.
    case "$profile" in
      linux-workstation) common_pkgs="{{packages_common_cli}} {{packages_common_workstation}}"
                         os_bucket="linux"
                         os_pkgs="{{packages_linux_workstation}}"
                         deps_recipe="install-deps-linux-workstation" ;;
      fedora-atomic-sway-workstation)
                         common_pkgs="{{packages_common_atomic}}"
                         os_bucket="linux"
                         os_pkgs="{{packages_linux_atomic}}"
                         deps_recipe="check-atomic-sway-prerequisites" ;;
      linux-remote)      common_pkgs="{{packages_common_cli}}"
                         os_bucket="linux"
                         os_pkgs="{{packages_linux_remote}}"
                         deps_recipe="install-deps-linux-remote" ;;
      mac-workstation)   common_pkgs="{{packages_common_cli}} {{packages_common_workstation}}"
                         os_bucket="macos"
                         os_pkgs="{{packages_macos_workstation}}"
                         deps_recipe="install-deps-mac-workstation" ;;
    esac

    # Emit sourceable assignment block.
    cat <<EOF
    profile="$profile"
    source="$source"
    common_pkgs="$common_pkgs"
    os_bucket="$os_bucket"
    os_pkgs="$os_pkgs"
    deps_recipe="$deps_recipe"
    EOF

[private]
_stow-bucket bucket *pkgs:
    #!/usr/bin/env bash
    set -euo pipefail
    for pkg in {{pkgs}}; do
      echo "Stowing $pkg from packages/{{bucket}}..."
      stow --no-folding -d packages/{{bucket}} -t ~ "$pkg"
    done

[private]
_unstow-bucket bucket *pkgs:
    #!/usr/bin/env bash
    set -euo pipefail
    for pkg in {{pkgs}}; do
      echo "Unstowing $pkg from packages/{{bucket}}..."
      stow -D -d packages/{{bucket}} -t ~ "$pkg" || true
    done

[private]
_stow-bucket-flag flag bucket *pkgs:
    #!/usr/bin/env bash
    set -euo pipefail
    for pkg in {{pkgs}}; do
      stow {{flag}} --no-folding -d packages/{{bucket}} -t ~ "$pkg"
    done

[private]
_plan-bucket bucket *pkgs:
    #!/usr/bin/env bash
    for pkg in {{pkgs}}; do
      echo "=== $pkg ==="
      stow -n -v --no-folding -d packages/{{bucket}} -t ~ "$pkg" 2>&1
    done

[private]
check-atomic-sway-prerequisites:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ ! -e /run/ostree-booted ]] || ! rpm -q fedora-release-identity-sway-atomic >/dev/null 2>&1; then
      echo "Run this setup on a booted Fedora Sway Atomic host." >&2
      exit 1
    fi
    if [[ "$(getent passwd "$(id -un)" | cut -d: -f7)" == */zsh ]]; then
      echo "Your login depends on Zsh. Run 'chsh -s /bin/bash' to keep login working across deployments. Ghostty will still prefer Zsh." >&2
    fi
    if ! command -v stow >/dev/null || ! command -v git >/dev/null || ! command -v zsh >/dev/null; then
      echo "Install Git, GNU Stow, and Zsh on the host before running setup. See README.md." >&2
      exit 1
    fi

# Install desktop apps in user space without layering RPMs on the Atomic host.
install-atomic-appimages:
    bash ./scripts/install-atomic-appimages.sh

# Reconcile the preferred browser without replacing unrelated MIME associations.
[private]
configure-atomic-browser:
    #!/usr/bin/env bash
    set -euo pipefail
    desktop=com.google.Chrome.desktop
    if ! command -v flatpak >/dev/null || ! flatpak info com.google.Chrome >/dev/null 2>&1; then
      echo "Chrome Flatpak not installed; keeping the current default browser."
      exit 0
    fi
    xdg-settings set default-web-browser "$desktop"
    xdg-mime default "$desktop" x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml
    echo "Chrome set as the default browser."

# Prefer dark appearance through the desktop portal and legacy GTK theme.
[private]
configure-atomic-appearance:
    #!/usr/bin/env bash
    set -euo pipefail
    gsettings set org.gnome.desktop.interface color-scheme prefer-dark
    gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark
    echo "Dark desktop appearance set."

# Install dependencies for the linux-workstation profile (Fedora dnf + GUI deps).
# Profile-blind: assumes it is being invoked on a Fedora host. Body lifted from
# the Linux branch of the legacy `install-deps` recipe (WRK-002 P3).
[private]
install-deps-linux-workstation:
    #!/usr/bin/env bash
    set -euo pipefail
    # Enable COPR repos for packages not in default Fedora repos
    sudo dnf copr enable atim/lazygit -y
    deps=(stow zsh zoxide fzf tmux neovim fd-find lazygit sway swaylock swayidle waybar mako wofi \
          grim slurp wl-clipboard wtype brightnessctl playerctl gtk-layer-shell \
          zsh-autosuggestions zsh-syntax-highlighting \
          ibm-plex-sans-fonts ibm-plex-mono-fonts \
           network-manager-applet nm-connection-editor gnome-keyring flatpak jq)
    echo "Installing with dnf: ${deps[*]}"
    sudo dnf install -y "${deps[@]}"
    just install-zellij
    just install-yazi
    just install-resvg
    just install-codex
    just install-opencode
    just install-flatpaks
    just install-handy
    just install-cliphist

# Install dependencies for the linux-remote profile (apt or dnf, CLI-only set,
# no GRUB/NVIDIA/flatpak/sway). Detects the package manager at runtime; fails
# loud on anything other than apt-get or dnf. Binary installers are idempotent
# and cover tools where distro packages can lag remote-profile requirements.
[private]
install-deps-linux-remote:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v apt-get >/dev/null; then
        pm=apt
    elif command -v dnf >/dev/null; then
        pm=dnf
    else
        echo "Unsupported package manager. linux-remote v1 supports apt and dnf only. PRs welcome." >&2
        exit 1
    fi
    cli_deps="stow zsh tmux zoxide fzf fd-find git curl unzip zsh-autosuggestions zsh-syntax-highlighting ripgrep jq bat"
    case "$pm" in
        apt) sudo apt-get update && sudo apt-get install -y $cli_deps ;;
        dnf) sudo dnf install -y $cli_deps ;;
    esac
    just install-neovim
    just install-zellij
    just install-yazi
    just install-lazygit
    just install-gh
    just install-codex
    just install-opencode

# Install dependencies for the mac-workstation profile (Homebrew). Profile-blind:
# assumes it is being invoked on a Darwin host. Body lifted from the Darwin
# branch of the legacy `install-deps` recipe (WRK-002 P3).
[private]
install-deps-mac-workstation:
    #!/usr/bin/env bash
    set -euo pipefail
    if ! command -v brew >/dev/null; then
        echo "Homebrew not found. Install from https://brew.sh" >&2
        exit 1
    fi
    # SketchyBar lives in a third-party tap, not core. Tap first so the
    # `brew install sketchybar` line below resolves.
    brew tap FelixKratz/formulae
    brew install stow zsh zoxide fzf zellij tmux neovim fd lazygit yazi sketchybar \
        zsh-autosuggestions zsh-syntax-highlighting
    # Cask installs are guarded for idempotency: brew --cask install errors
    # on already-installed in some versions. AeroSpace is in a third-party
    # tap (nikitabobko/tap), so install with the fully-qualified name; the
    # short name still works for the `brew list` idempotency probe.
    brew list --cask ghostty &>/dev/null || brew install --cask ghostty
    brew list --cask aerospace &>/dev/null || brew install --cask nikitabobko/tap/aerospace
    just install-opencode
    # Autostart sketchybar at login. Idempotent — `brew services start` is a
    # no-op if it's already running.
    brew services start sketchybar

# Install zellij from prebuilt binary, upgrading releases older than 0.44.0.
[private]
install-zellij:
    #!/usr/bin/env bash
    set -euo pipefail

    minimum_version="0.44.0"
    if command -v zellij >/dev/null; then
        current_version="$(zellij --version | sed -n '1s/^zellij \([0-9][0-9.]*\).*/\1/p')"
        if [[ "$current_version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
            major="${BASH_REMATCH[1]}"
            minor="${BASH_REMATCH[2]}"
            if (( major > 0 || minor >= 44 )); then
                echo "zellij $current_version already installed, skipping."
                exit 0
            fi
        fi
        echo "zellij ${current_version:-unknown} is older than $minimum_version, installing release binary."
    fi

    echo "Installing zellij from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    arch=$(uname -m)
    url="https://github.com/zellij-org/zellij/releases/latest/download/zellij-${arch}-unknown-linux-musl.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" | tar -xz -C "$tmpdir"
    install -m 755 "$tmpdir/zellij" "$local_bin/zellij"
    echo "zellij installed to $local_bin/zellij"
    "$local_bin/zellij" --version

# Install yazi from prebuilt binary
[private]
install-yazi:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v yazi >/dev/null; then
        echo "yazi already installed, skipping."
        exit 0
    fi
    echo "Installing yazi from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    arch=$(uname -m)
    url="https://github.com/sxyazi/yazi/releases/latest/download/yazi-${arch}-unknown-linux-musl.zip"
    echo "Downloading $url"
    curl -fsSL "$url" -o "$tmpdir/yazi.zip"
    unzip -o "$tmpdir/yazi.zip" -d "$tmpdir"
    install -m 755 "$tmpdir/yazi-${arch}-unknown-linux-musl/yazi" "$local_bin/yazi"
    install -m 755 "$tmpdir/yazi-${arch}-unknown-linux-musl/ya" "$local_bin/ya"
    echo "yazi installed to $local_bin/yazi"

# Install Neovim from the official release tarball. Ubuntu Noble ships 0.9.x,
# which is too old for current LazyVim, so linux-remote cannot rely on apt here.
[private]
install-neovim:
    #!/usr/bin/env bash
    set -euo pipefail

    minimum_version="0.11.2"
    if command -v nvim >/dev/null; then
        current_version="$(nvim --version | sed -n '1s/^NVIM v\([0-9][0-9.]*\).*/\1/p')"
        if [[ "$current_version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
            major="${BASH_REMATCH[1]}"
            minor="${BASH_REMATCH[2]}"
            patch="${BASH_REMATCH[3]}"
            if (( major > 0 || minor > 11 || (minor == 11 && patch >= 2) )); then
                echo "nvim $current_version already installed, skipping."
                exit 0
            fi
        fi
        echo "nvim ${current_version:-unknown} is older than $minimum_version, installing release binary."
    fi

    echo "Installing Neovim from GitHub release..."
    local_bin="$HOME/.local/bin"
    opt_dir="$HOME/.local/opt"
    mkdir -p "$local_bin" "$opt_dir"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT

    case "$(uname -m)" in
        x86_64)       nvim_arch=x86_64 ;;
        aarch64|arm64) nvim_arch=arm64 ;;
        *) echo "Unsupported arch for Neovim: $(uname -m)" >&2; exit 1 ;;
    esac

    archive="nvim-linux-${nvim_arch}"
    url="https://github.com/neovim/neovim/releases/latest/download/${archive}.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" -o "$tmpdir/${archive}.tar.gz"
    tar -xzf "$tmpdir/${archive}.tar.gz" -C "$tmpdir"
    rm -rf "$opt_dir/$archive"
    mv "$tmpdir/$archive" "$opt_dir/$archive"
    ln -sfn "$opt_dir/$archive/bin/nvim" "$local_bin/nvim"
    echo "nvim installed to $local_bin/nvim"
    "$local_bin/nvim" --version | head -n1

# Install resvg from prebuilt binary (SVG renderer, used by yazi for previews)
[private]
install-resvg:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v resvg >/dev/null; then
        echo "resvg already installed, skipping."
        exit 0
    fi
    echo "Installing resvg from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    url="https://github.com/linebender/resvg/releases/latest/download/resvg-linux-x86_64.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" | tar -xz -C "$tmpdir"
    install -m 755 "$tmpdir/resvg" "$local_bin/resvg"
    echo "resvg installed to $local_bin/resvg"

# Install lazygit from prebuilt binary. Lazygit's release filename embeds the
# version (e.g., lazygit_0.42.0_Linux_x86_64.tar.gz), so we query the GitHub
# API for the latest tag before constructing the URL.
[private]
install-lazygit:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v lazygit >/dev/null; then
        echo "lazygit already installed, skipping."
        exit 0
    fi
    echo "Installing lazygit from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    arch=$(uname -m)
    version=$(curl -fsSL "https://api.github.com/repos/jesseduffield/lazygit/releases/latest" \
        | grep -oE '"tag_name": *"v[^"]+"' | head -n1 | sed -E 's/.*"v([^"]+)".*/\1/')
    if [ -z "$version" ]; then
        echo "Failed to resolve lazygit latest version from GitHub API." >&2
        exit 1
    fi
    url="https://github.com/jesseduffield/lazygit/releases/download/v${version}/lazygit_${version}_Linux_${arch}.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" | tar -xz -C "$tmpdir"
    install -m 755 "$tmpdir/lazygit" "$local_bin/lazygit"
    echo "lazygit installed to $local_bin/lazygit"

# Install gh (GitHub CLI) from prebuilt binary. gh ships .deb/.rpm packages on
# its release page but binary-fetch is uniform across apt/dnf and matches the
# zellij/yazi/lazygit pattern. Tarball layout: gh_<v>_linux_<arch>/bin/gh.
[private]
install-gh:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v gh >/dev/null; then
        echo "gh already installed, skipping."
        exit 0
    fi
    echo "Installing gh (GitHub CLI) from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    case "$(uname -m)" in
        x86_64)  gh_arch=amd64 ;;
        aarch64) gh_arch=arm64 ;;
        *) echo "Unsupported arch for gh: $(uname -m)" >&2; exit 1 ;;
    esac
    version=$(curl -fsSL "https://api.github.com/repos/cli/cli/releases/latest" \
        | grep -oE '"tag_name": *"v[^"]+"' | head -n1 | sed -E 's/.*"v([^"]+)".*/\1/')
    if [ -z "$version" ]; then
        echo "Failed to resolve gh latest version from GitHub API." >&2
        exit 1
    fi
    url="https://github.com/cli/cli/releases/download/v${version}/gh_${version}_linux_${gh_arch}.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" | tar -xz -C "$tmpdir"
    install -m 755 "$tmpdir/gh_${version}_linux_${gh_arch}/bin/gh" "$local_bin/gh"
    echo "gh installed to $local_bin/gh"

# Install codex (OpenAI's coding agent CLI) from prebuilt binary. Codex ships a
# statically-linked musl binary per release; the tarball extracts to a single
# arch-triple-named executable that we rename to `codex` on install. Global
# config is source-controlled separately in ai-dotfiles (.codex/config.toml).
[private]
install-codex:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v codex >/dev/null; then
        echo "codex already installed, skipping."
        exit 0
    fi
    echo "Installing codex from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    case "$(uname -m)" in
        x86_64)  triple=x86_64-unknown-linux-musl ;;
        aarch64) triple=aarch64-unknown-linux-musl ;;
        *) echo "Unsupported arch for codex: $(uname -m)" >&2; exit 1 ;;
    esac
    url="https://github.com/openai/codex/releases/latest/download/codex-${triple}.tar.gz"
    echo "Downloading $url"
    curl -fsSL "$url" | tar -xz -C "$tmpdir"
    binary=$(find "$tmpdir" -maxdepth 1 -type f -name "codex-${triple}*" | head -n1)
    if [ -z "$binary" ]; then
        echo "Failed to locate extracted codex binary in $tmpdir." >&2
        exit 1
    fi
    install -m 755 "$binary" "$local_bin/codex"
    echo "codex installed to $local_bin/codex"
    "$local_bin/codex" --version

# Install OpenCode from its pinned official installer. The service contract
# requires this installer-owned path instead of Homebrew's executable path.
[private]
install-opencode:
    #!/usr/bin/env bash
    set -euo pipefail
    opencode_version="1.18.3"
    opencode_bin="$HOME/.opencode/bin/opencode"
    opencode_installer_url="https://raw.githubusercontent.com/anomalyco/opencode/v1.18.3/install"
    opencode_installer_sha256="fc3c1b2123f49b6df545a7622e5127d21cd794b15134fc3b66e1ca49f7fb297e"
    system_path="/usr/bin:/bin:/usr/sbin:/sbin"
    installed_version=""
    if [ -x "$opencode_bin" ]; then
        installed_version="$("$opencode_bin" --version 2>/dev/null || true)"
    fi
    if [ "$installed_version" = "$opencode_version" ]; then
        echo "OpenCode $opencode_version already installed at $opencode_bin, skipping."
        exit 0
    fi

    installer_file="$(mktemp "${TMPDIR:-/tmp}/opencode-installer.XXXXXX")"
    trap 'rm -f "$installer_file"' EXIT
    chmod 600 "$installer_file"
    PATH="$system_path" /usr/bin/curl -fsSL "$opencode_installer_url" -o "$installer_file"
    if [ -x /usr/bin/sha256sum ]; then
        installer_digest="$(/usr/bin/sha256sum "$installer_file")"
    elif [ -x /usr/bin/shasum ]; then
        installer_digest="$(/usr/bin/shasum -a 256 "$installer_file")"
    else
        echo "OpenCode installation requires sha256sum or shasum." >&2
        exit 1
    fi
    installer_digest="${installer_digest%% *}"
    if [ "$installer_digest" != "$opencode_installer_sha256" ]; then
        echo "OpenCode installer SHA-256 did not match the pinned v$opencode_version source." >&2
        exit 1
    fi

    PATH="$system_path" /bin/bash "$installer_file" --version "$opencode_version" --no-modify-path

    if [ ! -x "$opencode_bin" ] || [ "$("$opencode_bin" --version 2>/dev/null)" != "$opencode_version" ]; then
        echo "Expected executable OpenCode $opencode_version at $opencode_bin after installation." >&2
        exit 1
    fi
    echo "OpenCode $opencode_version installed at $opencode_bin."

# Install Handy speech-to-text from GitHub release. Handy ships signed .rpm
# packages; install via dnf so the desktop entry and /usr/bin/handy land in the
# normal places. Skip-if-installed matches the lazygit/gh pattern — manual
# `sudo dnf remove Handy && just install-handy` to bump versions.
[private]
install-handy:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v handy >/dev/null; then
        echo "handy already installed, skipping."
        exit 0
    fi
    echo "Installing Handy from GitHub release..."
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    arch=$(uname -m)
    case "$arch" in
        x86_64|aarch64) ;;
        *) echo "Unsupported arch for handy: $arch" >&2; exit 1 ;;
    esac
    version=$(curl -fsSL "https://api.github.com/repos/cjpais/Handy/releases/latest" \
        | grep -oE '"tag_name": *"v[^"]+"' | head -n1 | sed -E 's/.*"v([^"]+)".*/\1/')
    if [ -z "$version" ]; then
        echo "Failed to resolve Handy latest version from GitHub API." >&2
        exit 1
    fi
    rpm_name="Handy-${version}-1.${arch}.rpm"
    url="https://github.com/cjpais/Handy/releases/download/v${version}/${rpm_name}"
    echo "Downloading $url"
    curl -fsSL -o "$tmpdir/${rpm_name}" "$url"
    sudo dnf install -y "$tmpdir/${rpm_name}"
    echo "handy installed."

# Install cliphist (clipboard history manager) from GitHub release. Release
# artifacts are bare binaries named v<ver>-linux-<arch> (no archive). Skip-if-
# installed matches the gh/handy pattern.
[private]
install-cliphist:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -x "$HOME/.local/bin/cliphist" ] || command -v cliphist >/dev/null; then
        echo "cliphist already installed, skipping."
        exit 0
    fi
    echo "Installing cliphist from GitHub release..."
    local_bin="$HOME/.local/bin"
    mkdir -p "$local_bin"
    case "$(uname -m)" in
        x86_64)  cliphist_arch=amd64 ;;
        aarch64) cliphist_arch=arm64 ;;
        *) echo "Unsupported arch for cliphist: $(uname -m)" >&2; exit 1 ;;
    esac
    version=$(curl -fsSL "https://api.github.com/repos/sentriz/cliphist/releases/latest" \
        | grep -oE '"tag_name": *"v[^"]+"' | head -n1 | sed -E 's/.*"v([^"]+)".*/\1/')
    if [ -z "$version" ]; then
        echo "Failed to resolve cliphist latest version from GitHub API." >&2
        exit 1
    fi
    url="https://github.com/sentriz/cliphist/releases/download/v${version}/v${version}-linux-${cliphist_arch}"
    echo "Downloading $url"
    stage=$(mktemp "$local_bin/.cliphist.XXXXXX")
    trap 'rm -f "$stage"' EXIT
    curl -fsSL "$url" -o "$stage"
    chmod 755 "$stage"
    mv -fT "$stage" "$local_bin/cliphist"
    echo "cliphist installed to $local_bin/cliphist"

# Install flatpak apps
[private]
install-flatpaks:
    #!/usr/bin/env bash
    set -euo pipefail
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak install -y flathub md.obsidian.Obsidian
    # Force XWayland: native Wayland render path crashes on Nvidia (window never maps)
    flatpak override --user --nosocket=wayland md.obsidian.Obsidian
    echo "Flatpak apps installed."

# Install sway session entry (auto-detects NVIDIA at login time)
setup-sway-session:
    #!/usr/bin/env bash
    set -euo pipefail

    # Install sway-launch to a system-wide path so the display manager can find it
    sudo install -m 755 packages/linux/bin-linux/.local/bin/sway-launch /usr/local/bin/sway-launch
    echo "Installed /usr/local/bin/sway-launch"

    # Add a login session entry that uses sway-launch
    printf '%s\n' \
        '[Desktop Entry]' \
        'Name=Sway (Custom)' \
        'Comment=Sway via sway-launch (auto-detects NVIDIA)' \
        'Exec=/usr/local/bin/sway-launch' \
        'Type=Application' \
        'DesktopNames=sway;wlroots' \
        | sudo tee /usr/share/wayland-sessions/sway-custom.desktop > /dev/null
    echo "Installed /usr/share/wayland-sessions/sway-custom.desktop"

    # Remove the old nvidia-only session entry if present
    if [[ -f /usr/share/wayland-sessions/sway-nvidia.desktop ]]; then
        sudo rm /usr/share/wayland-sessions/sway-nvidia.desktop
        echo "Removed old sway-nvidia.desktop"
    fi

    # NVIDIA-specific kernel configuration
    if lspci | grep -qi nvidia; then
        echo "NVIDIA GPU detected. Installing kernel compatibility..."

        # Enable DRM kernel modesetting (required for Wayland)
        echo 'options nvidia_drm modeset=1 fbdev=1' | sudo tee /etc/modprobe.d/nvidia-drm.conf
        echo "Installed /etc/modprobe.d/nvidia-drm.conf"

        # Add nvidia_drm.modeset=1 to kernel cmdline if not already present
        if ! grep -q 'nvidia_drm.modeset=1' /etc/default/grub; then
            sudo sed -i 's/GRUB_CMDLINE_LINUX="\(.*\)"/GRUB_CMDLINE_LINUX="\1 nvidia_drm.modeset=1 nvidia_drm.fbdev=1"/' /etc/default/grub
            sudo grub2-mkconfig -o /boot/grub2/grub.cfg
            echo "Updated GRUB cmdline. A reboot is required for kernel params to take effect."
        else
            echo "GRUB cmdline already has nvidia_drm.modeset=1"
        fi
    else
        echo "No NVIDIA GPU detected, skipping kernel config."
    fi

# Reload running apps to pick up config changes
reload:
    #!/usr/bin/env bash
    echo "Reloading apps..."
    if [ "{{os}}" = "Linux" ]; then
        pgrep waybar >/dev/null && killall -SIGUSR2 waybar && echo "Reloaded waybar" || true
        pgrep mako >/dev/null && makoctl reload && echo "Reloaded mako" || true
        pgrep sway >/dev/null && swaymsg reload >/dev/null && echo "Reloaded sway" || true
    fi
    echo "Done!"
