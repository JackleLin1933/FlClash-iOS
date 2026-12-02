# FlClash iOS

基于 **SwiftUI (iOS 15.0+)** + **iOS `NEPacketTunnelProvider`** + **Mihomo (Clash.Meta) Go 内核** 的轻量级独立 iOS 代理客户端工程。

## 核心功能

- **YAML 配置管理**：支持从「文件」App 导入 `.yaml`/`.yml`、从订阅链接下载、或直接粘贴 YAML 内容，并支持查看、编辑、热重载与删除配置。
- **代理模式切换**：支持 **规则 (`rule`)**、**全局 (`global`)**、**直连 (`direct`)** 三种模式，未连接时持久保存，已连接时通过 IPC 实时热切换。
- **实时网速与流量监控**：每秒轮询展示实时上传/下载速度、双线实时网速曲线、累计流量、活跃连接数及 PacketTunnel 扩展内存占用。
- **节点延迟测速**：支持单个节点点击测速、当前节点快速测速及策略组「一键测速」（使用 `http://www.gstatic.com/generate_204`，并发数限制为 6，降低扩展内存峰值）。
- **iOS 50 MB 内存优化**：在 `PacketTunnel` 内核启动时自动设置 `GOMEMLIMIT=32MiB`、`GOGC=20`、关闭 `geodata-mode` 与 IPv6，并注入 `duped` `utun` 文件描述符到 `gvisor` TUN 栈。

---

## 目录结构

```text
D:\FlClash-iOS
├── .github/workflows/build-ios.yml   # GitHub Actions macOS 自动构建未签名 IPA
├── project.yml                       # XcodeGen 工程配置文件 (FlClashIOS + PacketTunnel)
├── scripts/build-core.sh             # 编译 Go MihomoCore.xcframework 脚本
├── core/
│   ├── go.mod                        # Go 模块依赖 (github.com/metacubex/mihomo)
│   ├── config_patch.go               # iOS TUN/DNS/内存配置自动补丁与 YAML 校验
│   ├── core.go                       # gomobile 导出接口 (启停/模式/网速/节点/测速)
│   └── core_test.go                  # Go 配置补丁单元测试
└── ios/
    ├── Shared/                       # 主 App 与 PacketTunnel 共享代码
    │   ├── AppConstants.swift        # App Group ID 与 Bundle ID 常量
    │   ├── Models.swift              # 代理模式、配置、网速、节点、IPC 数据模型
    │   ├── YAMLQuickParser.swift     # 纯 Swift 轻量 YAML 校验与摘要解析
    │   ├── ProfileStore.swift        # App Group 共享配置存储与持久化
    │   └── SpeedFormatter.swift      # 网速、流量、内存与延迟格式化
    ├── PacketTunnel/                 # iOS NetworkExtension 扩展
    │   ├── Info.plist
    │   ├── PacketTunnel.entitlements
    │   └── PacketTunnelProvider.swift
    └── App/                          # SwiftUI 主界面
        ├── Info.plist
        ├── FlClash.entitlements
        ├── FlClashApp.swift
        ├── Managers/VPNManager.swift
        └── Views/
            ├── ContentView.swift
            ├── DashboardView.swift
            ├── ProxiesView.swift
            └── ProfilesView.swift
```

---

## 编译与打包方式

由于 iOS 应用与 `XCFramework` 必须在 **macOS + Xcode** 环境下编译，提供以下两种方式：

### 方式一：GitHub Actions 云端 macOS 自动构建（推荐，无需本地 Mac）

1. 将 `D:\FlClash-iOS` 推送到你自己的 GitHub 仓库（确保包含 `.github/workflows/build-ios.yml`）。
2. 打开仓库页面 -> **Actions** -> 选择 **Build iOS IPA** -> 点击 **Run workflow**（也可在推入 `main` 分支后自动触发）。
3. 流水线会在 `macos-15` Runner 上自动执行：
   - 安装 Go 与 `gomobile`，运行 `scripts/build-core.sh` 编译 `ios/Frameworks/MihomoCore.xcframework`；
   - 安装 `xcodegen` 并生成 `FlClashIOS.xcodeproj`；
   - 使用 `xcodebuild archive` 生成无签名应用并打包为 `FlClashIOS-unsigned.ipa`。
4. 构建完成后，在 Actions 构建结果页面的 **Artifacts** 中下载 `FlClashIOS-unsigned-ipa`。

> **提示**：如你有 **TrollStore（巨魔，仅支持 iOS 14.0–16.6.1 与 17.0）** 或越狱环境，可直接安装未签名 IPA；普通新版 iOS 设备需要用付费 Apple 开发者账号的证书与描述文件重签后安装。

### 方式二：在 Mac + Xcode 本地编译与真机签名

1. 在 Mac 上确保已安装 **Xcode**、**Go (1.23+)**、**XcodeGen**（`brew install xcodegen`）。
2. 修改以下标识符为你自己的开发者账号配置（确保主 App 与扩展的 App Group 一致）：
   - `project.yml` 中的 `PRODUCT_BUNDLE_IDENTIFIER` 与 `DEVELOPMENT_TEAM`
   - `ios/Shared/AppConstants.swift` 中的 `appGroupID` 与 `tunnelBundleID`
   - `ios/App/FlClash.entitlements` 与 `ios/PacketTunnel/PacketTunnel.entitlements` 中的 `com.apple.security.application-groups`
3. 编译 Go 内核并生成 Xcode 工程：
   ```bash
   chmod +x scripts/build-core.sh
   ./scripts/build-core.sh
   xcodegen generate
   open FlClashIOS.xcodeproj
   ```
4. 在 Xcode 中分别选择 `FlClashIOS` 和 `PacketTunnel` 两个 Target，在 **Signing & Capabilities** 中选择你的付费 Apple Developer Team，连接 iPhone 后点击运行即可。

---

## iOS 权限与注意事项

- **NetworkExtension 权限限制**：iOS 系统的免费 Apple ID 无法签发 `com.apple.developer.networking.networkextension`（`packet-tunnel-provider`）与共享 `App Group` 权限。若需在常规未越狱 iPhone 上真机使用系统级 VPN 隧道，必须使用 **付费 Apple 开发者账号（\$99/年）** 签名（或 TestFlight / Ad-Hoc 分发）。
- **50 MB 扩展内存限制**：iOS 系统会强制终止内存超过约 50 MB 的 `PacketTunnel` 扩展进程。因此本工程在 Go 内核层已强制开启 `geodata-mode: false`、`GOMEMLIMIT=32MiB`、`GOGC=20` 与并发测速限流。建议避免导入包含超大完整 GeoSite/GeoIP 规则的订阅，或优先使用基于远程 `rule-providers` 精简后的配置。
