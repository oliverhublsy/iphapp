# XiaoO (HelloiPhone) 项目实现路径、外部配置与进展同步文档

> 本文档用于跨电脑快速同步当前项目的技术架构、外部依赖、CI/CD 配置、已实现功能细节以及 iPhone 端 SideStore 自动更新/续签配置，方便在任意电脑 `git pull` 后直接无缝继续开发。  
> 最后更新：2026-12-14（对应已发布版本 `XiaoO 1.0.22`，Commit `a9639f2`）

---

## 1. 整体实现路径

本项目采用 **Windows 开发 + 云端 macOS 极速编译 + iPhone 端 SideStore 一键更新与自动续签** 的无 Mac 开发链路：

```text
Windows（编写 Swift / SwiftUI 代码）
   │  git push origin main
   ▼
GitHub Actions（macos-26-intel + XcodeGen + Xcode 26 编译未签名 IPA）
   │  自动发布 GitHub Release (build-<N>) + 更新 source 分支 apps.json
   ▼
iPhone 端 SideStore（订阅仓库源，一键 UPDATE + 快捷指令每日凌晨自动续签）
```

- **代码仓库**：`https://github.com/oliverhublsy/iphapp.git`（公开仓库，GitHub Actions 标准 macOS Runner 免费且不限量）
- **应用名称**：`XiaoO`（工程目标名 `HelloiPhone`）
- **最低系统**：`iOS 17.0`（使用 Xcode 26 / iOS 26 SDK 编译，在 iOS 26 设备上自动呈现系统级液态玻璃悬浮 Tab 栏）
- **Bundle ID**：`com.example.helloiphone`（使用免费 Apple ID 签名时，SideStore 会自动重映射为带账号 Team ID 的新 ID）

---

## 2. 项目文件与功能模块全景

| 路径 | 作用与核心细节 |
|---|---|
| `project.yml` | XcodeGen 配置，自动包含 `Sources/` 下全部 `.swift` 文件并生成 `HelloiPhone.xcodeproj`（`CODE_SIGNING_ALLOWED=NO`） |
| `Support/Info.plist` | App 信息与权限声明：蓝牙 BLE、前台定位、后台持续定位（`UIBackgroundModes: location`）、URL Schemes（`orpheus` / `orpheuswidget` / `shortcuts`） |
| `Sources/HelloiPhoneApp.swift` | `@main` 入口，加载 `ContentView` |
| `Sources/ContentView.swift` | 根 `TabView` 容器，从左到右 3 个 Tab：**首页 (`house.fill`) → 蓝牙 (`dot.radiowaves.left.and.right`) → 轨迹 (`map.fill`)**；启动时自动激活定位记录与单次天气请求，并在离开轨迹 Tab 时自动退出全屏 |
| `Sources/HomeView.swift` | 首页容器：底层全屏 `.background` 承载互动小羊牧场（`SheepPastureBackgroundView`）；上层悬浮实时天气动态背景「下班听歌」按钮（独立纯黑衬底 + 彩带礼花动画 + 跳转网易云私人漫游）与底部半透明胶囊 7 天倒计时（不拦截触摸） |
| `Sources/SheepPastureView.swift` | 60Hz `CADisplayLink` + CoreGraphics 俯视微缩黏土风自主意识小羊牧场（详述见第 3.1 节） |
| `Sources/TrackView.swift` | 轨迹 Tab：全屏交互式足迹热力图 / 极简矢量路网、顶部里程/记录状态胶囊、全屏切换（隐藏/显示 Tab 栏）、底部悬浮工具条（记录/暂停、定位回中、地图/简约风切换、热力配色切换、GPX 导入、清空） |
| `Sources/TrackManager.swift` | 足迹 GPS 轨迹记录、持久化、GPX 导入、热力段聚合与状态 Toast |
| `Sources/HeatmapMapView.swift` | 原生 `MKMapView` 封装：暗黑地图热力图 + 极简纯黑/浅灰道路/高亮白线双风格渲染 |
| `Sources/MinimalRoadNetwork.swift` | 简约模式下的城市矢量路网拉取与缓存管理 |
| `Sources/WeatherManager.swift` | 单次定位实时天气获取 |
| `Sources/WeatherCardBackground.swift` | 首页「下班听歌」卡片的实时天气动态背景渲染 |
| `Sources/BluetoothManager.swift` | CoreBluetooth BLE 扫描、连接、服务/特征值发现、分包写入、收发日志、常用数据包持久化及**定时按序发包调度引擎** |
| `Sources/BluetoothViews.swift` | 蓝牙扫描列表、Services 详情页（含广播数据弹窗）、特征值读写调试页（含常用数据包勾选排序与**定时按序发送控制面板**） |
| `.github/workflows/build-ipa.yml` | GitHub Actions：默认在 `macos-26-intel` 编译未签名 IPA、发布 Release、更新 `source` 分支 `apps.json` 并保留最近 10 版 |
| `.github/scripts/generate_sidestore_source.py` | 自动读取 `Info.plist` 与 `project.yml`，生成/更新 SideStore 源 `apps.json` |
| `README.md` | 完整的 SideStore + Sideloadly 使用说明 |

---

## 3. 核心业务功能设计细节（便于后续继续迭代）

### 3.1 首页：自主意识互动小羊牧场（`Sources/SheepPastureView.swift`）
- **视觉与性能架构**：
  - 静态微缩黏土风牧场地形（多明度草坪田块、深绿树篱沟壑、零星碎野花、左侧蜿蜒天蓝小溪、偏右奶油土路、右下角金黄麦田、顶部/底部轻柔暗角）在 `layoutSubviews` 时离屏预渲染缓存为 `UIImage`；
  - 动态层由 60Hz `CADisplayLink` 逐帧更新与绘制：流动小溪水波、可食用嫩草丛、9 只自主小羊（按 Y 轴深度排序）、7 棵立体黏土树（含左下角标志性粉红樱花树）、顶部飘动带投影的 3D 奶油白云及 14 类物理粒子。
- **小羊自主意识 AI（`SheepAgent` + 13 种 `SheepState`）**：
  - 9 只小羊分别拥有独立性格（温顺 / 暴脾气 / 嗜睡 / 吃货 / 爱干净）与动态生理数值（`hunger`、`energy`、`cleanliness`、`annoyance`）。
  - 自主状态循环：散步（`wandering`）、低头啃草冒草屑（`grazing`）、蜷缩呼吸飘 `z z z` 睡觉（`sleeping`）、脏了沾泥点后自己跑去左侧小溪洗澡冒彩虹泡泡（`goingToBath` → `bathing`）、两只羊狭路相逢互相刨地冒 `💢` 后对顶爆火花（`fightPrepare` → `fightCharge` → `dizzy`）。
- **无手纯触摸交互（屏幕触摸即用户的手）**：
  - **戳睡着的小羊** → 惊跳弹起、红眼怒眉、鼻孔喷白气低头刨蹄蓄力，随后**暴怒朝手指位置猛冲撞击**（伴随重震动反馈、屏幕微震、冲击波与撞晕冒星 `💫`）。
  - **连戳醒着的小羊** → 初次蹦跳撒娇冒爱心，连戳惹烦也会暴怒冲撞。
  - **在小羊身上轻柔来回滑动抚摸** → 眯月牙笑眼、冒粉红腮红与爱心，生气时可摸顺毛消气。
  - **按住小羊拖离原位拎起** → 四条短腿半空乱蹬、投影留在草地；扔进小溪直接洗澡，扔到另一只羊面前直接触发打架。
  - **轻点空草坪** → 种出一丛嫩青草，召唤附近小羊跑来啃食；**轻点/划过小溪** → 荡开水波水花并吸引小羊来洗澡；**轻点绿树/粉红樱花树** → 树冠弹簧摇晃并洒落樱花瓣/嫩叶。
- **首页层级约束**：
  - `SheepPastureBackgroundView().ignoresSafeArea()` 严格位于 `HomeView` 的 `.background` 最底层并占满全屏；
  - 顶部「下班听歌」按钮及其独立纯黑+天气动效背景严格位于小羊场景上层（`.compositingGroup()` 隔离不串色）；底部倒计时加半透明暗色胶囊底且 `.allowsHitTesting(false)` 不阻挡小羊互动。

### 3.2 蓝牙调试：定时按顺序发送数据包（`BluetoothManager.swift` / `BluetoothViews.swift`）
- **位置**：蓝牙 Tab → 连接设备 → 任意可写（`Write` / `WriteWithoutResponse`）特征值详情页。
- **核心能力**：
  - **勾选与序号**：常用数据包每条左侧有圆形勾选框，按勾选顺序显示蓝色序号 `1, 2, 3…`，支持右上角「全选 / 取消全选」。
  - **顺序微调**：「定时按序发送」卡片内展示已选发送队列，支持 `↑` / `↓` 随时调整先后顺序。
  - **时间设定**：
    - 发送间隔支持快捷预设（`200ms` / `500ms` / `1秒` / `2秒` / `5秒`）及自定义精确输入（`秒` / `ms` 单位切换，最小 `50ms`）。
    - 支持「循环按序发送 / 单轮发送完自动停止」开关。
    - 支持可选「指定开始时间」（`DatePicker` 设定时:分，到点自动开始并实时倒计时；若设定时刻早于当前时刻自动顺延到次日）。
  - **运行保护与高亮**：发送中实时高亮当前发送中的包并写入收发日志；断开蓝牙连接、离开特征值页面或清空勾选时自动停止所有定时器防止泄漏。

### 3.3 主要本地持久化 Key（`UserDefaults` / `@AppStorage`）
| Key | 所在文件 | 用途 |
|---|---|---|
| `seven_day_origin_timestamp` | `HomeView.swift` | 首页 7 天循环倒计时起始时间戳 |
| `ble_filter_unnamed` | `BluetoothManager.swift` | 是否过滤无名称 BLE 设备 |
| `ble_auto_chunk_write` | `BluetoothManager.swift` | BLE 超长写入自动分包开关 |
| `ble_saved_packets_v1` | `BluetoothManager.swift` | 常用 BLE 数据包列表（JSON） |
| `ble_scheduled_packet_ids_v1` | `BluetoothManager.swift` | 定时发送已勾选数据包有序 ID 列表（JSON） |
| `ble_scheduled_interval_ms` | `BluetoothManager.swift` | 定时发送间隔毫秒数（默认 `1000`） |
| `ble_scheduled_loop` | `BluetoothManager.swift` | 定时发送是否循环（默认 `true`） |

---

## 4. 云端构建提速与 SideStore 源自动化配置

### 4.1 工作流逻辑（`.github/workflows/build-ipa.yml`）
1. **`build` 任务**（`push main`、`pull_request`、`workflow_dispatch` 触发）：
   - **默认 Runner 已切换为 `macos-26-intel`**（4 核 14GB，公开仓库免费且不限量，带 Xcode 26 / iOS 26 SDK），成功避开 `macos-latest`（arm64）晚间高峰排队 15 分钟超时取消的问题，实测几乎 **0 秒排队秒进编译**。
   - `workflow_dispatch` 支持手动在 `macos-26-intel` / `macos-15-intel` / `macos-15` / `macos-latest` 之间下拉切换。
   - `Install XcodeGen` 已配置 `HOMEBREW_NO_AUTO_UPDATE=1` 与 `HOMEBREW_NO_INSTALL_CLEANUP=1`，显著缩短环境准备耗时。
   - 按 `github.run_number` 自动生成版本号：`MARKETING_VERSION = 1.0.<N>`、`CURRENT_PROJECT_VERSION = <N>`，编译 Release / `iphoneos` 未签名包并打包为 `HelloiPhone.ipa`。
2. **`release` 任务**（仅在 `main` 分支的非 PR 事件下触发，运行于 `ubuntu-latest`）：
   - 使用仓库自带 `GITHUB_TOKEN`（无需额外配置 Secrets），自动发布 GitHub Release（Tag 为 `build-<N>`）并上传 `HelloiPhone.ipa`。
   - 检出独立 `source` 分支，调用 `.github/scripts/generate_sidestore_source.py` 更新 `apps.json` 与 `AppIcon.png` 并推送。
   - `apps.json` 与 GitHub Release 均自动保留**最近 10 个版本**，自动清理更早版本。

### 4.2 SideStore 订阅源地址
- `https://raw.githubusercontent.com/oliverhublsy/iphapp/source/apps.json`

---

## 5. 外部依赖与跨电脑环境准备

### 5.1 新 Windows 电脑接手开发需要准备
1. **Git**：安装并登录 GitHub 账号（确保 `git push origin main` 网络通畅；若走代理如本机 `127.0.0.1:7897` 需配置对应 Git 代理）。
2. **拉取代码**：`git clone https://github.com/oliverhublsy/iphapp.git`（或已有目录执行 `git pull`）。
3. **仅在重装 SideStore / 重写配对文件时才需要**：
   - **Apple 官网版 iTunes（Win64）**（不要用 Microsoft Store 版，用于提供 iOS USB 驱动）。
   - **`iloader`**（来自 `sidestore.io`）：用于数据线写入 SideStore 与配对文件（`Manage Pairing File -> Place`）。
4. **Windows 无 Xcode 编码注意事项**：
   - 新增 `.swift` 文件直接放在 `Sources/` 目录即可，`project.yml` 会自动收录，无需手改工程文件。
   - 避免使用 iOS 18+ 独占 API（部署目标 `iOS 17.0`）；三元颜色表达式尽量显式写 `Color.xxx`，复杂 SwiftUI 几何计算抽为独立纯函数，确保云端 Xcode 一次编过。

### 5.2 GitHub 端
- 仓库保持 **Public**（免费不限额 macOS Runner + SideStore 无鉴权拉取 `apps.json` 和 Release IPA）。
- 保持 Actions 工作流读写权限开启（工作流已声明 `permissions: contents: write`）。

### 5.3 iPhone 端已实测跑通的最终配置（Shadowrocket + SideStore + 快捷指令）
- **基础设置**：免费 Apple ID（最多 3 个侧载 App：SideStore + XiaoO 占 2 个，剩余 1 个名额，签名 7 天有效）；开启「开发者模式」并信任开发者证书。
- **主用本地回环方案（Shadowrocket 复用，零切换且拉取 GitHub 更稳）**：
  1. **Shadowrocket**：
     - `设置 → 隧道`：`强制路由` **关闭**、`包含所有网络` **关闭**、`包含本地网络` **关闭**。
     - `设置 → 其它`：`包含路由 10.7.0.1/32` **开启**、`排除路由 0.0.0.0/31` **关闭**。
  2. **SideStore**：
     - `Settings → Connection Config`：`Use Local VPN` **关闭**，`Device IP` 手动填入 **`10.7.0.1`**，`RemotePair Port` 留空（默认 `49152`），点 `Confirm` 保存并重启 SideStore。
     - `Settings → User Customizations`：`EMProxy (WireGuard) Server` 保持 **关闭**，`MINIMUXER BACKEND` 选 **`idevice`**。
  3. **网络依赖说明**：日常使用 XiaoO **不需要**开 Shadowrocket；仅在 SideStore 刷新签名或拉取更新安装包时，需要保持 **Wi-Fi + Shadowrocket 开启**。
- **快捷指令每日自动续签（防 7 天过期，已实测通过）**：
  - iPhone「快捷指令」→「自动化」→ 每天 `03:00`（**立即运行**，关闭运行时通知）：
    1. `获取 [无线局域网] 网络的 [网络名称]`
    2. `如果 [网络的详细信息] [有任何值]`（⚠️ 注意条件必须是「有任何值」，不要误选「是 任何值」）
    3. `连接 [Shadowrocket] VPN`（使用系统原生 VPN 动作，不要用 `Start Shadowrocket`，锁屏后台更稳）
    4. `等待 3 秒`
    5. `SideStore → Refresh All Apps`
- **常见排障速查（已实测解决）**：
  1. **系统设置里点「验证 App」无反应/失败**：原因是验证需访问 `ppq.apple.com` 被代理节点影响；**临时关闭 Shadowrocket**（必要时切 4G/5G 流量）点验证通过后再重开 Shadowrocket 即可。
  2. **SideStore 自身显示红色 `REVOKED`（快捷指令报 certificate revoked）**：原因是 `iloader` 安装的旧证书被 SideStore 首次签 XiaoO 时生成的新证书顶掉；保持 Wi-Fi + Shadowrocket 开启，在 SideStore `My Apps` 中长按 SideStore 重签并选 **`Keep App Extensions (Register App ID for Each Extension)`** 对齐证书，之后 SideStore 与 XiaoO 共用同一张证书不再互相吊销。
  3. **备选回环方案**：若不用 Shadowrocket，可退回官方 `WireGuard` App + SideStore 开启 `EMProxy (WireGuard) Server` + `Use Local VPN = ON`（清空 `Device IP`）。

---

## 6. 近期版本迭代记录

| Build / 版本 | Commit | 核心变更 | 状态 |
|---|---|---|---|
| `1.0.16` | `8f5196f` | 接入 GitHub Actions 自动发布 Release 与 `source` 分支 SideStore `apps.json` 源 | ✅ 已发布 |
| `1.0.17` | `f9d0310` | 新增项目实现与同步文档 `PROJECT_SYNC.md` | ✅ 已发布 |
| `1.0.18` | `c58a5f3` | Tab 栏新增「轨迹」项并迁移地图背景；首页尝试蜂窝表盘 | ✅ 已发布 |
| `1.0.19` | `5baeba3` | 工作流默认切换至 `macos-26-intel` 避开 arm64 拥堵并加速 XcodeGen 安装 | ✅ 已发布 |
| `1.0.20` | `1eec38a` | 调整 Tab 栏顺序为「首页 / 蓝牙 / 轨迹」；重构 120Hz `UIScrollView` 蜂窝桌面 | ✅ 已发布 |
| `1.0.21` | `b037334` | 蓝牙特征值页新增「定时按序发送数据包」（勾选排序、自定义间隔、循环/单轮、预约开始） | ✅ 已发布 |
| `1.0.22` | `a9639f2` | 删除蜂窝桌面；首页背景重构为 60Hz 俯视微缩黏土风自主意识互动小羊牧场 | ✅ 已发布 |

---

## 7. 后续可扩展方向（备忘）
- 若需避免纯改 `.md` 文档触发云端 macOS 编译，可在 `.github/workflows/build-ipa.yml` 的 `push` 下增加 `paths-ignore: ['**.md']`。
- 若未来 `macos-26-intel` 也偶发排队拥堵，可接入 **Codemagic**（免费 500 分钟/月 M2 Mac）编译并回写到同一 GitHub Release + `source` 分支，SideStore 端零改动。
- 首页小羊牧场可继续扩展：昼夜光影变化（联动 `WeatherManager` 实时天气在下雨时让小羊躲树下/打伞、下雪时草坪变雪地）、牧场小羊命名或喂食计数、蓝牙定时发包预设方案组保存等。
