# HelloiPhone — 不用 Mac 也能做的 iOS 原生 SwiftUI App

整条链路：

```
Windows（写 SwiftUI 代码）
   │  git push
   ▼
GitHub Actions（云端 macOS + Xcode 编译，产出“未签名 IPA”）
   │  下载构建产物
   ▼
Windows 上的 Sideloadly（用免费 Apple ID 签名）
   │  USB 数据线
   ▼
iPhone（安装运行真正的原生 App）
```

## 项目结构

| 路径 | 说明 |
|---|---|
| `Sources/HelloiPhoneApp.swift` | App 入口（`@main`） |
| `Sources/ContentView.swift` | 主界面：计数器 + 触感反馈 + 设备信息 |
| `Sources/Assets.xcassets` | App 图标 |
| `Support/Info.plist` | App 配置 |
| `project.yml` | XcodeGen 配置，云端据此自动生成 `.xcodeproj`（Windows 上不用手写工程文件） |
| `.github/workflows/build-ipa.yml` | GitHub Actions：在 macOS 上编译并打包 `HelloiPhone.ipa` |

---

## 第 1 步：在 Windows 上准备软件（只需做一次）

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
cd C:\Users\Administrator\.gemini\antigravity\scratch\HelloiPhone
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
