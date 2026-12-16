<p align="center">
  <img src="./Resources/Icon.png" width="128" height="128" alt="Rayon 應用程式圖示">
</p>

# Rayon

[English](./README.md) · [简体中文](./README.zh-Hans.md) · **繁體中文**

Rayon 是適用於 Mac、iPhone 和 iPad 的原生 SSH 用戶端。你可以用它管理 FreeBSD、Linux 和 macOS
伺服器，使用以 [Ghostty](https://ghostty.org) 為基礎的終端機、SFTP 檔案傳輸、程式碼編輯、即時資源監控與遠端桌面。

[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2015%2B%20%7C%20iOS%2018%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Resources/Screenshots/home-dark.jpg">
  <img alt="macOS 上的 Rayon 主畫面，在半透明桌面材質上展示快速連線與側邊欄。" src="./Resources/Screenshots/home-light.jpg">
</picture>

## 安裝

```sh
brew install --cask mizorewww/tap/rayon          # 穩定版
brew install --cask mizorewww/tap/rayon@nightly  # Nightly 預覽版
```

以上指令安裝上游發行版。要使用目前分支的變更，請在執行 macOS 15 或以上版本的 Apple Silicon Mac 上從原始碼建置。

## 功能

- **每台伺服器整合終端機、檔案、編輯器、監控與遠端桌面**，工具列一鍵切換。
- **原生 Ghostty 終端機**：GPU 繪製、600+ 主題、半透明背景與視覺化設定（[Ghostty 設定支援範圍](Foundation/RayonTerminal/CONFIGURATION.md)）。
- **快速連線、ProxyJump 與 Cloudflare Access**：支援 `user@host:port`、伺服器名稱或完整 `ssh` 指令，直連 Cloudflare Tunnel 主機不需安裝 `cloudflared`。
- **在 Mac 上用 Secretive 登入**。將每把公鑰加入目標伺服器帳號的 `~/.ssh/authorized_keys`。在 Rayon 中為每把公鑰各自建立一個身分，選擇 **SSH 代理程式 → Secretive**，再貼上對應公鑰。多個身分可以使用相同的 SSH 使用者名稱，也可以各自填寫暱稱以便區分。將身分指派給伺服器後，連線時依照 Secretive 的提示授權即可，無需修改 `SSH_AUTH_SOCK`。若要在這台 Mac 上為新身分預填使用者名稱，可到 **設定 → 連線 → SSH** 填寫 **預設 SSH 使用者名稱**。
- **Mac 版 SFTP 平行下載**。檔案面板會自動分塊平行讀取大型檔案，批次下載或下載資料夾時最多同時傳輸 4 個檔案。
- **在 Mac、iPhone 和 iPad 上監控伺服器**。無需安裝代理程式即可查看 FreeBSD、Linux 和 macOS 伺服器的 CPU、記憶體、磁碟、網路和程序。Mac 版另提供選單列監控。在相容的主機上還能監控 NVIDIA GPU。
- **遠端桌面**：內建 VNC 與 UU 遠端支援。
- **共用身分、批次程式碼片段、連接埠轉送、資料夾分組**與可選 **iCloud 同步**。
- **iPhone 與 iPad 版**共用同一套終端機、資料與設定，可從原始碼建置。

## 從原始碼建置

需要 Xcode 26 或以上版本（Swift 6.2）。在專案目錄執行 `make build` 一次建置 arm64 Mac 版和 iOS 模擬器版，也可用 `make build-macos` 或 `make build-ios` 單獨建置其中一個平台。

```sh
bash Workflow/Scripts/install-macos.sh   # Release 建置並安裝到 /Applications
```

也可以開啟 `App.xcworkspace`，選擇 Mac 或 iOS 18+ 目標執行 **Rayon** scheme。
iCloud 同步簽署說明請見 [docs/icloud-sync.md](docs/icloud-sync.md)。

## 參與貢獻

歡迎到 [issues](https://github.com/mizorewww/Rayon/issues) 回報問題或送出 Pull Request，送出前請先執行測試：

```sh
make test
```

## 授權

[MIT](./LICENSE)。第三方授權請見 [Resources/LICENSE](./Resources/LICENSE)。
