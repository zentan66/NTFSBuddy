# NTFSBuddy

<p align="center">
  <b>轻量、原生、满速的 macOS NTFS 读写挂载助手（菜单栏常驻应用）</b><br/>
  <sub>支持 macOS 14 Sonoma / 15 Sequoia / 26 Tahoe · Apple Silicon (arm64) · 免内核扩展 · 无需恢复模式降级安全策略</sub>
</p>

---

## 核心特性

- **免内核扩展（Kext-less）**：基于用户态 `FUSE-T` + 深度定制的 `ntfs-3g`，无需重启进入恢复模式降低 Apple Silicon 系统安全级别，也不依赖付费 Apple Developer FSKit 受限签名。
- **开箱即用、零外部依赖**：打包后的 `NTFSBuddy.app` 已内嵌全部运行时（`ntfs-3g`、`ntfs-3g.probe`、`go-nfsv4`、`libfuse-t.dylib`），通过 `127.0.0.1` 本地回环挂载，**无需安装 Homebrew、无需全局安装 FUSE-T、不修改 `/etc/hosts`**。
- **满速物理读取（原生 `/dev/rdisk` DMA + 双缓冲异步预读）**：
  - 针对 macOS XNU 内核 `/dev/disk*` 缓冲块设备 4 KiB 同步拆包瓶颈（默认仅 ~60 MB/s），在 `libntfs-3g` 层实现了 **`/dev/rdisk*` 裸字符设备直通 + 2×2 MiB 乒乓双缓冲后台线程异步 DMA 预读 + 8 MiB 元数据 4 路组相联缓存**。
  - 所有写入均采用 **Write-Through 直写落盘 + 扇区对齐 RMW + 即时读缓存失效**，无脏写回缓存，兼顾满速吞吐与拔盘数据安全。
- **完整访达（Finder）扩展属性兼容**：
  - 自动启用 `streams_interface=openxattr` + `namedattr` + `nfc` + `noappledouble`。
  - 内置 **Apple SFM 冒号扩展属性映射补丁**（将 `com.apple.metadata:kMDItemWhereFroms` 等属性名中的 `:` 无损映射为 `U+F022`），彻底解决访达拖入图片/下载文件报 **`错误代码 100093` / `100022`** 的问题，且插回 Windows 可无警告通过 `chkdsk`。
- **数据安全第一**：
  - 挂载读写前自动通过 `ntfs-3g.probe --readwrite` 检测 **Windows 休眠 / 快速启动（退出码 14）**、**脏卷未安全弹出（退出码 15）** 与 **元数据损坏（退出码 13）**；一旦发现异常，拒绝强制写入并自动回退为安全只读模式。
  - **一键安全推出**：先执行 `sync` 刷盘并等待 `ntfs-3g` 完成元数据落盘退出，再调用 `diskutil eject` 断电弹出。
- **原生 SwiftUI 菜单栏体验**：
  - 基于 `DiskArbitration` 实时监听外接盘插拔（零轮询耗电），展示容量进度条、读写状态、一键打开访达、切换只读/读写、冲突驱动提醒（如 iBoysoft / Paragon / Tuxera）以及可选的一键免密自动挂载。

---

## 实测性能基准（`iostat -Id` 硬件计数器核验）

测试硬件：Apple Silicon Mac（macOS 26.3.1）+ **TOSHIBA 2.0 TB USB 3.0 外接机械硬盘**（每次测试前重新卸载挂载清空页面缓存，并通过 `iostat -Id disk4` 核验真实 USB 物理传输字节数）：

| 方案 | 420.4 MiB 冷读耗时 | `iostat` 物理 USB 传输量 | 平均单次 USB 传输块 | 实测连续读取速度 |
| :--- | :---: | :---: | :---: | :---: |
| 商业内核驱动基准（`.kext`） | `3.04 s` | `~421 MiB` | 内核 DMA | **`144.9 MB/s`**（盘片外圈物理上限） |
| 标准 `ntfs-3g + FUSE-T`（默认 `/dev/disk` + 32K RPC） | `7.15 s` | `~424 MiB` | `4 KiB` 同步块 | `61.7 MB/s` |
| `ntfs-3g` 单缓冲 `/dev/rdisk` + `1 MiB rwsize` | `5.76 s` | `428.0 MiB` | `2048 KiB` | `76.6 MB/s`（受限于 DMA 与 IPC 串行等待） |
| **NTFSBuddy（`/dev/rdisk` 乒乓双缓冲异步预读 + 8M 元数据缓存）** | **`3.09 s`** | **`424.0 MiB`（213 次传输）** | **`2038 KiB`** | **`142.8 MB/s`（`136.2 MiB/s`，达物理上限 98.6%）** |

---

## 架构概览

```text
┌────────────────────────────────────────────────────────────────────┐
│  NTFSBuddyApp (Swift 6 + SwiftUI MenuBarExtra)                     │
│  • 菜单栏弹窗 / 磁盘容量与状态卡片 / 脏盘保护提示 / 4 标签设置窗口     │
├────────────────────────────────────────────────────────────────────┤
│  NTFSBuddyCore                                                     │
│  • DiskArbitrationMonitor : 实时监听磁盘插拔与挂载变化               │
│  • DiskInfoParser         : 融合 diskutil + mount + ntfs-3g 进程表 │
│  • VolumeHealthInspector  : 解析 ntfs-3g.probe 休眠与脏卷退出码     │
│  • NTFSMountController    : 卸载 → 健康探测 → 读写挂载 → 安全推出    │
│  • PasswordlessHelperMgr  : 可选受限 root 辅助脚本免密配置与一键清理 │
├────────────────────────────────────────────────────────────────────┤
│  内嵌自包含运行时 (Contents/Resources/runtime)                      │
│  • FUSE-T 1.2.9 (libfuse-t.dylib + go-nfsv4, rwsize=1MiB, 127.0.0.1)│
│  • 定制版 ntfs-3g (/dev/rdisk 异步双缓冲 DMA + SFM 冒号 xattr 映射)  │
└────────────────────────────────────────────────────────────────────┘
```

---

## 安装与使用

### 方式一：使用打包好的安装包（推荐）

执行打包脚本后，`dist/` 目录下会生成两种 macOS 安装文件，任选其一即可：

- **拖拽安装镜像**：`dist/NTFSBuddy-1.0.0-arm64.dmg`（打开后将 `NTFSBuddy.app` 拖入 `Applications`）
- **向导安装包**：`dist/NTFSBuddy-1.0.0-arm64.pkg`（双击按提示自动安装到 `/Applications/NTFSBuddy.app`）

> **首次打开提示（针对分享给朋友的场景）**
> 本项目为个人开源工具，未使用付费 Apple Developer ID 公证。从网络传输后首次打开若提示“无法验证开发者”或“已损坏”，请在终端执行一次以下命令解除下载隔离属性：
>
> ```bash
> xattr -cr /Applications/NTFSBuddy.app
> ```

### 日常操作流程

1. 启动 **NTFSBuddy**，屏幕右上角菜单栏会出现移动硬盘图标。
2. 若系统中装有其他商业 NTFS 驱动（如赤友 iBoysoft / Paragon / Tuxera），无需卸载也可直接点击 NTFSBuddy 中的 **「开启读写」** 切换接管；若长期使用 NTFSBuddy，建议关闭其他工具的自动挂载避免抢盘。
3. 拔下硬盘前，请点击磁盘右侧的 **「安全推出」** 按钮，确保缓存完整刷盘。

### 可选：开启插盘免密自动读写

1. 点击菜单栏面板右上角齿轮 → **「环境与免密」** → 点击 **「开启免密自动挂载」**（仅需系统管理员授权一次）。
2. 打开菜单栏底部的 **「插盘自动开启读写」** 开关。
3. 随时可在同一设置页点击 **「关闭并清理免密配置」** 彻底移除 `/etc/sudoers.d/ntfsbuddy` 与辅助脚本。

---

## 从源码构建

### 环境要求

- macOS 14.0+（Apple Silicon `arm64`）
- Xcode 16+ / Swift 6.0+
- 编译 `ntfs-3g` 所需的构建工具（仅构建机器需要，最终用户无需安装）：
  ```bash
  brew install autoconf automake libtool pkg-config git
  ```

### 一键构建与打包命令

所有下载、编译、补丁应用与打包操作均严格在项目目录内部完成，不会修改任何系统文件：

```bash
# 1. 拉取 FUSE-T 与 ntfs-3g 源码，应用 macOS SFM xattr 与 /dev/rdisk 异步 DMA 补丁并编译内嵌运行时
./scripts/build-ntfs3g.sh

# 2. 运行 Swift 单元测试（包含真实合成 NTFS 镜像探针验证）
swift test

# 3. 编译 Release 版并组装自包含的 dist/NTFSBuddy.app
./scripts/build-app.sh

# 4. 生成 .dmg 拖拽安装包与 .pkg 向导安装包
./scripts/package-dmg.sh
./scripts/package-pkg.sh
```

---

## 目录结构

```text
NTFSBuddy/
├── Package.swift                             # SwiftPM 工程配置 (macOS 14+ / Swift 6)
├── Resources/
│   ├── Info.plist                            # 菜单栏常驻应用元数据 (LSUIElement=true)
│   └── ntfsbuddy-helper.sh                   # 参数严格校验的挂载/探测/推出辅助脚本
├── Sources/
│   ├── NTFSBuddyCore/                        # 核心业务逻辑与磁盘管理库
│   │   ├── Models/                           # DiskVolume, MountOptions, AppSettings, BuddyError
│   │   ├── Disk/                             # DiskArbitrationMonitor, DiskInfoParser, VolumeHealthInspector, NTFSMountController
│   │   ├── Runtime/                          # RuntimeLocator, ShellRunner, EnvironmentChecker
│   │   └── Privilege/                        # PasswordlessHelperManager
│   └── NTFSBuddyApp/                         # SwiftUI 菜单栏弹窗与设置窗口界面
├── Tests/NTFSBuddyCoreTests/                 # 单元测试套件
├── scripts/
│   ├── patches/macos-sfm-xattr.patch         # ntfs-3g 补丁：SFM 冒号 xattr 映射 + /dev/rdisk 异步双缓冲 DMA
│   ├── build-ntfs3g.sh                       # 编译零外部依赖的 ntfs-3g + FUSE-T 运行时
│   ├── generate-icon.swift                   # CoreGraphics 矢量生成多尺寸 AppIcon.icns
│   ├── build-app.sh                          # 组装并自签名 dist/NTFSBuddy.app
│   ├── package-dmg.sh                        # 生成 dist/NTFSBuddy-1.0.0-arm64.dmg
│   └── package-pkg.sh                        # 生成 dist/NTFSBuddy-1.0.0-arm64.pkg
├── LICENSE                                   # MIT 许可证（NTFSBuddy 自身源码）
└── THIRD_PARTY_NOTICES.md                    # 第三方组件许可说明（ntfs-3g GPLv2 / FUSE-T 非商业免费）
```

---

## 开源许可与声明

- 本仓库中的 Swift 源码与构建脚本采用 [MIT License](./LICENSE) 开源。
- 使用构建脚本生成的二进制应用包内嵌了独立的 [`ntfs-3g`](https://github.com/macos-fuse-t/ntfs-3g)（GPL-2.0-or-later）与 [`FUSE-T`](https://github.com/macos-fuse-t/fuse-t)（非商业免费许可），仅限个人与朋友非商业使用。详情请参阅 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
