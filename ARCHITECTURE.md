# Architecture

This repo makes development environments repeatable across workstations and remote machines. Git owns reviewed defaults; applications can maintain mutable state; EFS intentionally shares selected live state between machines. Keep these boundaries explicit when changing setup.

The [README](README.md) contains commands and operational details. This document records the major choices and their reasons; update it when those choices change.

## Machine requirements

| Profile | Needs | Boundary |
| --- | --- | --- |
| `linux-workstation` | Fedora CLI tools, Ghostty, Sway desktop, OpenCode Web through Tailscale | Full interactive workstation |
| `fedora-atomic-sway-workstation` | Fedora Sway Atomic with Git, Just, GNU Stow, Zsh, fzf, jq, IBM Plex Sans, and IBM Plex Mono | Personal user settings and Waybar on the stock Sway session |
| `mac-workstation` | Homebrew CLI tools, Ghostty, AeroSpace desktop | macOS equivalents of the shared environment |
| `linux-remote` | Headless CLI tools on apt/dnf systems, OpenCode backend, AI config, optional EFS | No desktop packages or Tailscale dependency |

Desired Codex coverage is CLI on every profile and desktop app on workstations only. The conventional Linux workstation and remote profiles install the CLI. The Atomic workstation and macOS profiles leave Codex installation to the user. The Codex version-pinning policy remains undecided.

## Setup and ownership

[justfile](justfile) resolves an explicit profile, prepares dependencies, checks conflicts, stows packages, then provisions profile-specific services where applicable. The Atomic workstation checks [host prerequisites](scripts/atomic-prerequisites.sh) before linking user settings and Sway drop-ins and applying browser and appearance preferences. The same Bash script can stage missing packages on explicit request, even when Just is unavailable. The account login shell stays independent of layered packages. `profile=` overrides `DOTFILES_PROFILE`; missing selection fails. [bootstrap.sh](bootstrap.sh) defaults to `linux-remote` for remote provisioning.

Public OS/tool configuration lives here. Common packages plus OS-specific packages compose each profile; Stow links them into the home directory. Filesystem-based OS separation keeps shared config readable. Preserve the [loader contract](README.md#3-loader-contract--5-rules) when extending it.

Private `ai-dotfiles` owns portable agent instructions, skills, and preferences. The Atomic workstation and remote profiles automatically run [setup-ai-dotfiles.sh](scripts/setup-ai-dotfiles.sh); the remote profile also runs [setup-efs-state.sh](scripts/setup-efs-state.sh). The Atomic profile uses the private HTTPS checkout under `~/code/ai-dotfiles` and supports the same opt-out. Other workstations manage AI configuration separately. Keeping installation here and AI defaults there avoids duplicating ownership.

## Git, EFS, and machine-local state

| Home | Purpose |
| --- | --- |
| Git | Reviewed, reproducible defaults and portable preferences; never credentials |
| EFS | Live mutable configuration and useful history/session state, writable by connected machines without a Git round trip |
| Machine-local | Host-specific paths, trust decisions, services, caches, runtime databases, and long-lived credentials |

EFS sharing is intentional, not merely a backup. It does not provide application-level conflict resolution for concurrent writers. Revocable login tokens may also be shared on a single-user EFS volume; never commit them.

The [EFS setup](README.md#efs-runtime-state) supports two layouts: Mode A mounts EFS over home and excludes paths back to prebuilt storage; Mode B (recommended) mounts EFS at `/efs-home` and symlinks selected files/directories into it, leaving Codex state local. Mode A shares anything not excluded. Its defaults do **not** exclude every agent cache/database, so the machine-local boundary above still needs explicit exclusions for those paths.

## Codex configuration

`~/.codex/config.toml` mixes portable preferences with app-written settings and host-specific data. A direct symlink into Git lets app writes dirty the source checkout; replacing the whole file can erase useful settings.

Instead, `ai-dotfiles` merges managed defaults into the effective config. Its current `scripts/sync_codex_config.py` manages top-level scalar preferences and preserves other root settings and all TOML tables. Portable desktop preferences and plugin selections should also be managed declaratively where appropriate; host-specific fields should remain local. **Gap:** table-level ownership is not implemented.

Codex configuration, authentication, sessions, and runtime state belong on local storage. Mode B creates no Codex EFS links. Existing links and storage overrides require separate migration; setup does not relocate existing Codex data. Mode A requires an explicit `.codex` exclusion to keep it local.

## Other integration choices

**Zed:** workstation profiles stow shared Vim, theme, and autosave preferences from `packages/common/zed`. The active settings file links into Git, so edits through Zed change the checkout and require a commit/push to reach another machine. Install Zed separately; credentials, sessions, and caches remain local.

**OpenCode:** `linux-workstation` and `linux-remote` use one loopback user service for Web and `oc`, so terminal and browser share sessions. `linux-workstation` publishes it through Tailscale Serve. Credentials belong in local `server.env`. See the [service contract](README.md#16-opencode-web-service-linux).

**Install sources:** use upstream distributions and verify provenance separately from deciding whether to pin versions. OpenCode currently pins its official installer and checks its hash. Codex currently downloads an unpinned official GitHub release without a checksum check and skips any existing `codex` executable; this does not enforce upgrades or validate an existing installation's source.
