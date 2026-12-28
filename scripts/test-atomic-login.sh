#!/usr/bin/env bash
# Run on Linux with bubblewrap. Use a read-only host and fake account tools.
set -euo pipefail
cd "$(dirname "$0")/.."

# Arrange a Bash account with Zsh on PATH, as during a live package install.
fixture=$(mktemp -d)
trap 'rm "$fixture"/{getent,sudo,zsh,usermod,chsh} && rmdir "$fixture"' EXIT
printf '#!/bin/sh\necho "tester:x:1000:1000::/home/tester:/bin/bash"\n' > "$fixture/getent"
printf '#!/bin/sh\necho "$@"\n' > "$fixture/sudo"
chmod +x "$fixture/"*
for tool in zsh usermod chsh; do ln -s /usr/bin/true "$fixture/$tool"; done
sandbox=(bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /run
         --setenv USER tester --setenv PATH "$fixture:/usr/bin")

# Act and assert that the standalone recipe cannot change an Atomic login.
for mode in interactive noninteractive; do
    output=$("${sandbox[@]}" --dir /run/ostree-booted just setup-login-shell "$mode")
    [[ "$output" != *usermod* && "$output" != *'changed tester'* ]] || {
        echo "Atomic login changed in $mode mode: $output" >&2
        exit 1
    }
done

# A conventional remote host still gets its requested Zsh login.
output=$("${sandbox[@]}" just setup-login-shell)
[[ "$output" == *"usermod --shell $fixture/zsh tester"* ]] || {
    echo "Remote login change missing: $output" >&2
    exit 1
}
echo "Login shell regression test passed"
