<p align="center">
  <img src="./Resources/Icon.png" width="128" height="128" alt="Rayon 应用图标">
</p>

# Rayon

[English](./README.md) · **简体中文** · [繁體中文](./README.zh-Hant.md)

Rayon 是适用于 Mac、iPhone 和 iPad 的原生 SSH 客户端。你可以用它管理 FreeBSD、Linux 和 macOS
服务器，使用基于 [Ghostty](https://ghostty.org) 的终端、SFTP 文件传输、代码编辑、实时资源监控和远程桌面。

[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2015%2B%20%7C%20iOS%2018%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Resources/Screenshots/home-dark.jpg">
  <img alt="macOS 上的 Rayon 主界面，在半透明桌面材质上展示快速连接与侧边栏。" src="./Resources/Screenshots/home-light.jpg">
</picture>

## 安装

```sh
brew install --cask mizorewww/tap/rayon          # 稳定版
brew install --cask mizorewww/tap/rayon@nightly  # Nightly 预览版
```

以上命令安装上游发行版。要使用当前分支的改动，请在运行 macOS 15 或更高版本的 Apple Silicon Mac 上从源码构建。

## 功能

- **每台服务器集成终端、文件、编辑器、监控与远程桌面**，工具栏一键切换。
- **原生 Ghostty 终端**：GPU 渲染、600+ 主题、半透明背景与可视化设置（[Ghostty 配置覆盖说明](Foundation/RayonTerminal/CONFIGURATION.md)）。
- **快速连接、ProxyJump 与 Cloudflare Access**：支持 `user@host:port`、服务器名称或完整 `ssh` 命令，直连 Cloudflare Tunnel 主机无需安装 `cloudflared`。
- **在 Mac 上用 Secretive 登录**。将每把公钥加入目标服务器账号的 `~/.ssh/authorized_keys`。在 Rayon 中为每把公钥分别新建一个身份，选择 **SSH 代理 → Secretive**，再粘贴对应公钥。多个身份可以使用同一个 SSH 用户名，也可以各自填一个昵称方便区分。将身份分配给服务器后，连接时按 Secretive 的提示授权即可，无需修改 `SSH_AUTH_SOCK`。想在这台 Mac 上为新身份预填用户名，可到 **设置 → 连接 → SSH** 填写 **默认 SSH 用户名**。
- **Mac 版 SFTP 并发下载**。文件面板自动分块并发读取大文件，批量下载或下载文件夹时最多同时传输 4 个文件。
- **在 Mac、iPhone 和 iPad 上监控服务器**。无需安装代理即可查看 FreeBSD、Linux 和 macOS 服务器的 CPU、内存、磁盘、网络和进程。Mac 版还提供菜单栏监控。在兼容的主机上还可监控 NVIDIA GPU。
- **远程桌面**：内置 VNC 与 UU 远程支持。
- **共享身份、批量代码片段、端口转发、文件夹分组**及可选 **iCloud 同步**。
- **iPhone 与 iPad 版**共享同一套终端、数据与设置，可从源码构建。

## 从源码构建

需要 Xcode 26 或更高版本（Swift 6.2）。在项目目录运行 `make build` 同时构建 arm64 Mac 版和 iOS 模拟器版，也可用 `make build-macos` 或 `make build-ios` 单独构建其中一个平台。

```sh
bash Workflow/Scripts/install-macos.sh   # Release 构建并安装到 /Applications
```

也可以打开 `App.xcworkspace`，选择 Mac 或 iOS 18+ 目标运行 **Rayon** scheme。
iCloud 同步签名说明见 [docs/icloud-sync.md](docs/icloud-sync.md)。

## 参与贡献

欢迎在 [issues](https://github.com/mizorewww/Rayon/issues) 提交反馈或发起 Pull Request，提交前请先运行测试：

```sh
make test
```

## 许可证

[MIT](./LICENSE)。第三方许可证见 [Resources/LICENSE](./Resources/LICENSE)。
