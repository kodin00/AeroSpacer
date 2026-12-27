# AeroSpacer

AeroSpacer is an i3-like tiling window manager for macOS.

Fork of [AeroSpace](https://github.com/nikitabobko/AeroSpace) by Nikita Bobko and contributors, licensed under the [MIT License](./legal/LICENSE.txt).

## Key features

- Tree-based tiling window management inspired by [i3](https://i3wm.org/)
- Fast virtual workspace emulation without relying on native macOS Spaces
- Does not require disabling SIP (System Integrity Protection)
- Plain-text TOML configuration
- CLI-first interface with manpages and shell completions
- Multi-monitor support

## Install

Build from source on macOS using Xcode and [mise](https://mise.jdx.dev):

1. Install Xcode from the Mac App Store and install mise (`brew install mise`).
2. Trust and install the pinned toolchain and tools from the repository root:
   ```bash
   mise trust && mise install --locked
   ```
3. To build a release app bundle (`AeroSpacer.app`), create a self-signed code-signing certificate named `aerospace-codesign-certificate` in `Keychain Access.app` (see [dev-docs/development.md](./dev-docs/development.md)).
4. Build and install:
   ```bash
   ./install-from-sources.sh
   ```
   This runs `./build-release.sh` (which also builds docs and shell completions, requiring Ruby/Bundler and Rust/fish) and installs it locally as the `aerospace-dev` Homebrew cask via `brew-install-path`.
   For a debug build without Xcode or a signing certificate, run `./build-debug.sh` and `./run-debug.sh` (prefix commands with `mise exec --` if mise is not activated in your shell).

AeroSpacer is not notarized by Apple.

## Usage

- Configuration file: `~/.aerospace.toml` (or `${XDG_CONFIG_HOME}/aerospace/aerospace.toml`)
- CLI binary: `aerospace`

Documentation in this repository:

- [Guide](./docs/guide.adoc)
- [Commands](./docs/commands.adoc)
- [Goodies](./docs/goodies.adoc)
- [Default config](./docs/config-examples/default-config.toml)

## macOS compatibility

- Runs on macOS 13+
- Builds from source on macOS 15+

## Development

See [dev-docs/development.md](./dev-docs/development.md) for setup, build scripts, and testing notes.
