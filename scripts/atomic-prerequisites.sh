#!/usr/bin/env bash
# Standalone so a rollback that removes Just can be repaired from this checkout.
set -euo pipefail

case "$#:${1:-}" in
    0:|1:--install) ;;
    *) echo "Usage: bash scripts/atomic-prerequisites.sh [--install]" >&2; exit 2 ;;
esac
if [[ ! -e /run/ostree-booted ]] || ! rpm -q fedora-release-identity-sway-atomic >/dev/null 2>&1; then
    echo "Run this setup on a booted Fedora Sway Atomic host." >&2
    exit 1
fi

if [[ "$(getent passwd "$(id -un)" | cut -d: -f7)" == */zsh ]]; then
    echo "Your login depends on Zsh. Run 'chsh -s /bin/bash' to keep login working across deployments. Ghostty will still prefer Zsh." >&2
fi

missing=()
for tool in git just stow zsh fzf jq; do
    command -v "$tool" >/dev/null || missing+=("$tool")
done
for font in ibm-plex-sans-fonts ibm-plex-mono-fonts; do
    rpm -q "$font" >/dev/null || missing+=("$font")
done

if (( ${#missing[@]} )); then
    echo "Missing Fedora Sway Atomic prerequisites: ${missing[*]}" >&2
    install=(rpm-ostree install --allow-inactive "${missing[@]}")
    if [[ ${1:-} != --install ]]; then
        echo "Run: ${install[*]}" >&2
        echo "Reboot into the updated deployment, then rerun this check." >&2
        exit 1
    fi
    "${install[@]}"
    echo "Reboot into the updated deployment, then rerun this check."
    exit 0
fi

echo "Fedora Sway Atomic prerequisites are available in this session."
if ! command -v zellij >/dev/null && [[ ! -x "$HOME/.local/bin/zellij" ]]; then
    echo "Install Zellij separately to use the project launcher and tab switcher." >&2
fi

# Layered packages alone cannot tell us which tools the base image provides.
if ! pending=$(rpm-ostree status --json 2>/dev/null | jq 'any(.deployments[]; .staged or (.booted and .["live-replaced"]))'); then
    echo "Could not check deployment status. Verify again after reboot." >&2
elif [[ "$pending" == true ]]; then
    echo "A staged or live deployment is present. After reboot run: bash scripts/atomic-prerequisites.sh" >&2
fi
