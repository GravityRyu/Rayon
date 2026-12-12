<p align="center">
  <img src="./Resources/Icon.png" width="128" height="128" alt="Rayon's app icon">
</p>

# Rayon

**English** · [简体中文](./README.zh-Hans.md) · [繁體中文](./README.zh-Hant.md)

A native macOS app for the FreeBSD, Linux and macOS servers you look after: an SSH terminal
built on [Ghostty](https://ghostty.org), SFTP file transfer, code editor, live resource
monitor and remote desktop, side by side for every server.

[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Resources/Screenshots/home-dark.jpg">
  <img alt="Rayon on macOS showing Quick Connect and the sidebar over a translucent desktop backdrop." src="./Resources/Screenshots/home-light.jpg">
</picture>

## Install

```sh
brew install --cask mizorewww/tap/rayon          # Stable
brew install --cask mizorewww/tap/rayon@nightly  # Nightly
```

The commands above install the upstream release. To use the changes in this checkout,
build from source on an Apple Silicon Mac running macOS 15 or later.

## Features

- **Terminal, Files, Editor, Monitor and Desktop** for every server, with a toolbar switcher between them.
- **Native Ghostty terminal**: GPU rendering, 600+ themes, translucent background and visual settings ([Ghostty config coverage](Foundation/RayonTerminal/CONFIGURATION.md)).
- **Quick Connect, ProxyJump & Cloudflare Access**: connect via `user@host:port`, a saved server name or full `ssh` command, and reach Cloudflare Tunnel hosts without installing `cloudflared`.
- **Secretive on Mac**. Add each public key to the intended server account's `~/.ssh/authorized_keys`. In Rayon, create a separate identity for each key, choose **SSH Agent → Secretive**, and paste the matching public key. You can reuse the same SSH username and give each identity a nickname to tell them apart. Assign the identity to its server and approve the connection in Secretive when prompted. No changes to `SSH_AUTH_SOCK` are needed. To prefill the username for new identities on this Mac, set **Default SSH username** under **Settings → Connection → SSH**.
- **Parallel SFTP downloads**. The file browser reads large files in concurrent chunks and downloads up to four files at a time, including files inside folders.
- **Agentless server monitor** for FreeBSD, Linux and macOS with CPU, memory, disks, network, processes and a menu bar view. NVIDIA GPU monitoring is available on supported hosts.
- **Remote desktop** over VNC and UU Remote.
- **Shared identities, batch snippets, port forwarding, folders** and optional **iCloud Sync**.

## Build from source

Requires Xcode 26 or later (Swift 6.2). From this checkout, `make build` builds only
the arm64 Mac app in `.build/DerivedData/Build/Products/Debug/Rayon.app`.

```sh
bash Workflow/Scripts/install-macos.sh   # Release build, installed to /Applications
```

Or open `App.xcworkspace` and run the **Rayon** scheme on your Mac.
Signing for iCloud sync is covered in [docs/icloud-sync.md](docs/icloud-sync.md).

## Contributing

Issues and pull requests are welcome at [mizorewww/Rayon](https://github.com/mizorewww/Rayon/issues). Run the test suite before submitting:

```sh
make test
```

## License

[MIT](./LICENSE). Third-party licenses are listed in [Resources/LICENSE](./Resources/LICENSE).
