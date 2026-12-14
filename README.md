# HelloiPhone — 不用 Mac 也能做的 iOS 原生 SwiftUI App

整条链路（推荐 SideStore 手机端自动签名与源更新）：

```
Windows（写 SwiftUI 代码）
   │  git push origin main
   ▼
GitHub Actions（云端 macOS + Xcode 编译未签名 IPA）
   │  自动发布 GitHub Release + 更新 source 分支的 apps.json
   ▼
iPhone 上的 SideStore（订阅源，一键安装 / 更新 + 快捷指令每日自动续签）
```

> 也保留了传统的 Sideloadly（Windows 数据线签名）方式作为备选，见下方说明。

## 项目结构

| 路径 | 说明 |
|---|---|
| `Sources/HelloiPhoneApp.swift` | App 入口（`@main`） |
| `Sources/ContentView.swift` | 主界面 |
| `Sources/Assets.xcassets` | App 图标 |
| `Support/Info.plist` | App 配置与权限说明 |
| `project.yml` | XcodeGen 配置，云端据此自动生成 `.xcodeproj`（Windows 上不用手写工程文件） |
| `.github/workflows/build-ipa.yml` | GitHub Actions：编译 `HelloiPhone.ipa`，发布 Release 并生成 SideStore 源 `apps.json` |
| `.github/scripts/generate_sidestore_source.py` | 生成 / 更新 SideStore 源清单 `apps.json`（自动保留最近 10 个版本） |

---

## 推荐方案：SideStore 手机端更新与自动续签

### 1. 首次准备（只需用一次电脑）

1. 按 [SideStore 官方文档](https://docs.sidestore.io/) 在 iPhone 上安装 SideStore，并用电脑生成一次配对文件（Pairing File）导入 SideStore。
2. 在 iPhone 上开启**开发者模式**（设置 → 隐私与安全性 → 开发者模式）并信任你的免费 Apple ID 证书（设置 → 通用 → VPN 与设备管理）。
3. **如果你之前用 Sideloadly 装过本 App**：SideStore 签名会生成带新 Team ID 的 Bundle ID，在系统里算两个 App。首次用 SideStore 安装前，建议先导出重要本地数据（如足迹轨迹），再删除旧版本。

### 2. 配置本地回环 VPN（优先复用 Shadowrocket，避免 VPN 冲突）

iOS 同一时间只能启用一个 VPN。如果手机已安装 **Shadowrocket**，可直接复用它代替 StosVPN / LocalDevVPN：

1. 打开 **Shadowrocket** → **设置** → **其它** → 开启 **包含路由 10.7.0.1/32**，然后断开并重新连接。
2. 打开 **SideStore** → **设置** → **连接配置（Connection Config）** → 关闭 **Use Local VPN**，将设备 IP / Endpoint 设为 `10.7.0.1`（不同版本选项名称可能略有差异）。
3. 在 SideStore 中刷新或安装 App 时，保持 Shadowrocket 处于已连接状态。

> 如果 Shadowrocket 回环不通，可退回使用 StosVPN / LocalDevVPN，仅在刷新时临时切换过去。

### 3. 在 SideStore 中添加本仓库更新源

打开 SideStore → **Sources（源）** → 右上角 **+**，添加以下源地址：

```text
https://raw.githubusercontent.com/oliverhublsy/iphapp/source/apps.json
```

添加后，即可在 SideStore 中直接看到 **XiaoO**，点 **FREE / GET** 安装；以后每次 `git push origin main` 编译完成后，在 SideStore 里直接点 **UPDATE** 即可升级到最新版本（版本号自动递增为 `1.0.<run_number>`）。

### 4. 配置快捷指令每日自动刷新（防 7 天过期）

打开 iPhone 自带的 **快捷指令（Shortcuts）** → **自动化** → 新建个人自动化：

- **触发条件**：例如每天凌晨 03:00（或「充电时」），选择 **立即运行**。
- **执行操作**：
  1. （可选）**设置 VPN**：连接 Shadowrocket（或 StosVPN）。
  2. **SideStore** → **Refresh All Apps（刷新所有 App）**。

---

## 备选方案：Sideloadly 数据线签名（传统流程）

### 第 1 步：在 Windows 上准备软件（只需做一次）

1. **Git**：已安装。
2. **GitHub 账号**：https://github.com 。
3. **iTunes（务必装 Apple 官网的 Win64 安装版，不要装 Microsoft Store 版）**
   https://www.apple.com/itunes/download/win64 。Sideloadly 依赖其中的 USB 驱动和 Apple 组件。
4. **Sideloadly**：https://sideloadly.io 下载 Windows 版并安装。
5. 用数据线连接 iPhone，iPhone 上弹出“要信任此电脑吗？”时点 **信任**。打开 iTunes，能看到手机图标就说明驱动没问题。

## 第 2 步：把代码推送到 GitHub

1. 在 GitHub 上新建一个**空仓库**，例如 `HelloiPhone`（不要勾选自动生成 README）。
   - 公开仓库：GitHub Actions 的 macOS 运行时间免费且不限量。
   - 私有仓库：使用免费额度，macOS 按 10 倍计时，这个小项目一次编译约 3–5 分钟，额度够用。
2. 在本目录下打开 PowerShell 执行（本地仓库已初始化并完成首次提交）：

```powershell
cd D:\work\Tem\iphone_app
git remote add origin https://github.com/<你的用户名>/HelloiPhone.git
git push -u origin main
```

首次推送时会弹出浏览器让你登录 GitHub 授权。

## 第 3 步：云端编译，下载 IPA

1. 打开仓库页面 → **Actions** 标签页，可以看到 `Build unsigned IPA` 正在运行（也可以点 **Run workflow** 手动触发）。
2. 等变成绿色 ✅（约 3–5 分钟）。
3. 点进这次运行，页面底部 **Artifacts** 里下载 `HelloiPhone-ipa`（是一个 zip）。
4. 解压，得到 `HelloiPhone.ipa`。

> 如果运行失败（红色 ❌），点进失败的步骤查看日志，把报错内容发给 AI 帮你修改。

## 第 4 步：用 Sideloadly 签名并安装到 iPhone

1. 数据线连接 iPhone，打开 Sideloadly，左上角设备列表里选中你的 iPhone。
2. 把 `HelloiPhone.ipa` 拖到 Sideloadly 左侧的 IPA 图标上。
3. **Apple account** 填写你的 Apple ID（建议专门注册一个小号用来签名）。
4. 点 **Start**，输入 Apple ID 密码；若开启了双重认证，再输入手机上收到的验证码。
5. 看到 `Done.` 即安装完成。

## 第 5 步：在 iPhone 上首次信任并运行

1. **开启开发者模式（iOS 16 及以上必需）**：
   设置 → 隐私与安全性 → 拉到最下方 **开发者模式** → 打开 → 按提示重启 → 重启后再点“打开”确认。
   （如果看不到这个选项，先用 Sideloadly 装一次 App，选项就会出现。）
2. **信任开发者证书**：
   设置 → 通用 → VPN 与设备管理 → 找到你的 Apple ID → **信任**。
3. 回到桌面，点开 **HelloiPhone** 🎉

---

## 日常开发循环

```
改 Sources/*.swift  →  git commit + git push  →  Actions 自动编译
→ 下载新 IPA  →  Sideloadly 再装一次（覆盖安装，数据保留）
```

```powershell
git add .
git commit -m "改了点什么"
git push
```

要升级版本号：修改 `project.yml` 里的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`。

## 免费 Apple ID 的限制（务必了解）

| 限制 | 说明 |
|---|---|
| **7 天有效期** | 签名 7 天后过期，App 会闪退。用 Sideloadly 重新安装一次即可续期（数据保留）。Sideloadly 也支持同一 Wi-Fi 下自动续签。 |
| 最多 3 个侧载 App | 同一台设备同时最多 3 个用免费账号签名的 App。 |
| App ID 数量 | 每 7 天最多注册 10 个 App ID（Bundle ID）。不要频繁改 Bundle ID。 |
| 部分能力不可用 | 推送通知、iCloud、Apple Pay、App Groups 等需要付费开发者账号的能力不可用。 |

## 常见问题

- **Sideloadly 找不到设备**：确认安装的是 Apple 官网版 iTunes；换一根原装数据线；手机解锁并点“信任”。
- **安装时报 “Guru Meditation” / 登录失败**：多半是 Apple ID 密码或网络问题，重试，或在 Sideloadly 的 Advanced Options 里检查设置。
- **打开 App 提示“不受信任的开发者”**：完成第 5 步的“信任开发者证书”。
- **App 突然打不开**：超过 7 天，重新用 Sideloadly 安装一次。
- **想在 Windows 上预览 UI**：Windows 上没法运行 SwiftUI 预览，只能靠真机安装验证；所以建议每次改动小一点、勤提交。
