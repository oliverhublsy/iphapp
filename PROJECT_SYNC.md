# XiaoO (HelloiPhone) 项目实现路径、外部配置与进展同步文档

> 本文档用于跨电脑快速同步当前项目的技术架构、外部依赖、CI/CD 配置以及 iPhone 端侧载排障进度。  
> 最后更新：2026-12-14

---

## 1. 整体实现路径

本项目采用 **Windows 开发 + 云端 macOS 编译 + iPhone 端自动签名更新** 的无 Mac 开发链路：

```text
Windows（编写 SwiftUI 代码）
   │  git push origin main
   ▼
GitHub Actions（macos-latest + XcodeGen + Xcode 编译未签名 IPA）
   │  自动发布 GitHub Release (build-<N>) + 更新 source 分支 apps.json
   ▼
iPhone 端 SideStore（订阅仓库源，一键安装/更新 + 快捷指令每日自动续签）
```

- **代码仓库**：`https://github.com/oliverhublsy/iphapp.git`（公开仓库，GitHub Actions macOS Runner 免费）
- **应用名称**：`XiaoO`（工程目标名 `HelloiPhone`）
- **最低系统**：`iOS 17.0`
- **Bundle ID**：`com.example.helloiphone`（使用免费 Apple ID 签名时，SideStore / Sideloadly 会自动重映射为带账号 Team ID 的新 ID）

---

## 2. 项目文件与功能模块

| 路径 | 作用 |
|---|---|
| `project.yml` | XcodeGen 配置，云端 macOS 据此生成 `HelloiPhone.xcodeproj`（`CODE_SIGNING_ALLOWED=NO`） |
| `Support/Info.plist` | App 信息与权限声明：蓝牙 BLE、前台定位、后台持续定位（`UIBackgroundModes: location`）、URL Schemes |
| `Sources/HelloiPhoneApp.swift` | `@main` 入口 |
| `Sources/ContentView.swift` | 主界面 Tab 容器（首页 / 蓝牙 / 轨迹） |
| `Sources/HomeView.swift` | 首页：实时天气「下班听歌」卡片 + 全屏互动小羊牧场背景 + 7 天倒计时 |
| `Sources/SheepPastureView.swift` | 60Hz 俯视微缩黏土风自主意识小羊牧场（吃草/睡觉/洗澡/打架/被戳暴怒冲撞/抚摸/拖拽） |
| `Sources/TrackView.swift` | 轨迹 Tab：暗黑足迹热力图 / 极简白线矢量路网 + 全屏切换 + GPX 导入与控制 |
| `Sources/TrackManager.swift` | 足迹轨迹记录与管理 |
| `Sources/HeatmapMapView.swift` | GPS 足迹热力图与 GPX 导入视图 |
| `Sources/MinimalRoadNetwork.swift` | 极简暗色矢量路网与轨迹渲染 |
| `Sources/WeatherManager.swift` | 单次定位实时天气获取 |
| `Sources/WeatherCardBackground.swift` | 天气动态背景卡片 |
| `Sources/BluetoothManager.swift` | 蓝牙 BLE 扫描与连接管理 |
| `Sources/BluetoothViews.swift` | 蓝牙 BLE 调试界面与报文管理 |
| `.github/workflows/build-ipa.yml` | GitHub Actions：编译未签名 IPA、发布 Release、更新 SideStore 源并清理旧版本 |
| `.github/scripts/generate_sidestore_source.py` | 自动读取 `Info.plist` 与 `project.yml`，生成/更新 SideStore 源 `apps.json` |
| `README.md` | 完整的 SideStore + Sideloadly 使用说明 |

---

## 3. 云端构建与 SideStore 源自动化配置

### 3.1 工作流逻辑（`.github/workflows/build-ipa.yml`）
1. **`build` 任务**（`push main`、`pull_request`、`workflow_dispatch` 触发，运行于 `macos-latest`）：
   - 按 `github.run_number` 自动生成版本号：`MARKETING_VERSION = 1.0.<N>`、`CURRENT_PROJECT_VERSION = <N>`。
   - 安装 `xcodegen` 并生成工程，使用 `xcodebuild` 编译 `Release` / `iphoneos`（不签名），打包为 `HelloiPhone.ipa` 上传 Artifact。
2. **`release` 任务**（仅在 `main` 分支的非 PR 事件下触发，运行于 `ubuntu-latest`）：
   - **无需额外配置 GitHub Secrets**：直接使用仓库自带的 `GITHUB_TOKEN`（工作流已声明 `permissions: contents: write`）。
   - 创建或更新 GitHub Release（Tag 为 `build-<N>`），上传 `HelloiPhone.ipa`。
   - 检出（或新建）独立的 `source` 分支，复制 `AppIcon.png`，调用 `.github/scripts/generate_sidestore_source.py` 生成/更新 `apps.json` 并推送到 `source` 分支（避免推到 `main` 触发循环构建）。
   - `apps.json` 与 GitHub Release 均默认保留**最近 10 个版本**，自动清理更早的 Release 和 Tag。

### 3.2 SideStore 订阅源地址
- `https://raw.githubusercontent.com/oliverhublsy/iphapp/source/apps.json`

---

## 4. 外部依赖与跨电脑环境准备

### 4.1 新 Windows 电脑需要准备
1. **Git**：安装并登录 GitHub 账号（如使用代理，例如本机曾使用 `127.0.0.1:7897`，需确保 `git push` 网络通畅）。
2. **Apple 官网版 iTunes（Win64）**：不要用 Microsoft Store 版，用于提供 iOS USB 驱动。
3. **`iloader`**（来自 `sidestore.io` / `docs.sidestore.io`）：仅在首次安装 SideStore 或配对文件失效时需要用数据线连接电脑写入配对文件（`Manage Pairing File -> Place`）。

### 4.2 GitHub 端
- 仓库保持 **Public**（私有仓库会消耗免费额度的 macOS Runner 分钟数，且公开仓库可让 SideStore 无鉴权直接拉取 `apps.json` 与 Release IPA）。
- 确保仓库 `Settings -> Actions -> General -> Workflow permissions` 允许工作流读写内容（工作流文件内已显式配置 `contents: write`）。

### 4.3 iPhone 端
- **免费 Apple ID**：最多同时安装 3 个侧载 App（SideStore 占 1 个 + XiaoO 占 1 个，剩余 1 个名额）；签名有效期 7 天。
- **系统设置**：开启「开发者模式」（设置 → 隐私与安全性 → 开发者模式），并信任对应的 Apple ID 开发者证书（设置 → 通用 → VPN 与设备管理）。
- **本地回环 VPN 方案**（因 `StosVPN` / `LocalDevVPN` 已从 App Store 下架，且免费 Apple ID 无法自签拥有 `NetworkExtension` 权限的 VPN App）：
  - **主用方案（WireGuard + EMProxy）**：从外区 App Store 下载官方 **`WireGuard`** App；在 SideStore 设置中开启 `EMProxy (WireGuard) Server`，导出配置并导入 WireGuard 开启（注意：**仅 Wi-Fi 下可用**，且需关闭其他 VPN）。
  - **备选方案（Shadowrocket 回环）**：若用 Shadowrocket 替代，需在 Shadowrocket 设置 → 其它中开启「包含路由 `10.7.0.1/32`」，在 SideStore `Connection Config` 中关闭 `Use Local VPN` 并设 Device IP 为 `10.7.0.1`。
- **自动续签**：在 iPhone「快捷指令」→「自动化」中建立定时/充电触发，在连接 Wi-Fi 与对应 VPN 后调用 SideStore 的 `Refresh All Apps`。

---

## 5. 当前进展与排障记录

### 5.1 已完成事项
1. **放弃 Sideloadly Wi-Fi 自动续签 & 排除 LiveContainer**：
   - Sideloadly Wi-Fi 自动续签未跑通；LiveContainer 不适合本 App（本 App 依赖后台定位 `UIBackgroundModes: location` 与蓝牙 BLE，容器沙盒下后台易被系统挂起），最终选定 **SideStore**。
2. **云端自动发布链路已验证通过**：
   - Commit `8f5196f` 已推送到 `main`。
   - GitHub Actions Run `#16` 编译并发布成功，已生成 Release `build-16`（`XiaoO 1.0.16`）与 `source` 分支 `apps.json`。
3. **iPhone 端 SideStore 进度**：
   - 已通过 `iloader` 完成 SideStore 安装与配对文件写入。
   - 已从 App Store 安装官方 **`WireGuard`**，并在 SideStore 开启 `EMProxy (WireGuard) Server`、导出配置导入 WireGuard 连接。
   - 过程中曾遇 `-1005`（网络断连）、`-45063`（Pending ADI session）、`503`（Apple 认证接口拒收/限流）及 Nightly 版提示 `select pairing file`；最终使用 **SideStore Stable + WireGuard** 已成功登录 Apple ID，并已成功添加仓库的 `apps.json` 更新源。

### 5.2 已跑通的 Shadowrocket + SideStore + 自动续签配置（2026-12-14 实测通过）
- **最终采用方案（Shadowrocket 复用回环，日常零切换）**：
  1. **Shadowrocket**：`设置 -> 隧道` 保持 `强制路由` / `包含所有网络` 关闭；`设置 -> 其它` 开启 `包含路由 10.7.0.1/32`、`排除路由 0.0.0.0/31` 关闭。
  2. **SideStore**：`Settings -> Connection Config` 关闭 `Use Local VPN`，手动填 `Device IP = 10.7.0.1` 并保存；`User Customizations` 中 `EMProxy (WireGuard) Server` 保持关闭、`MINIMUXER BACKEND` 选 `idevice`。
  3. **首次验证与证书对齐**：首次在系统「设置 → 通用 → VPN 与设备管理」点验证若卡住，临时关一下 Shadowrocket 直连验证后再开启；若 SideStore 自身显示 `REVOKED`，直接在 `My Apps` 中长按 SideStore 重签并选 `Keep App Extensions (Register App ID for Each Extension)` 对齐证书。
  4. **快捷指令每日自动续签**：每天 `03:00` 立即运行：`获取无线局域网的网络名称` → `如果 网络的详细信息 有任何值` → `连接 Shadowrocket VPN` → `等待 3 秒` → `Refresh All Apps`。
- **最新功能迭代**：
  - Tab 栏顺序调整为「首页 / 蓝牙 / 轨迹」，地图背景与足迹热力图完整位于 `TrackView.swift`。
  - 蓝牙特征值调试页新增「定时按序发送数据包」（支持勾选与序号排序、自定义 ms/秒 间隔、循环/单轮、预约时刻启动）。
  - 删除蜂窝桌面，首页背景升级为 `SheepPastureView.swift` 自主意识互动小羊牧场。
