import NTFSBuddyCore
import SwiftUI

struct SettingsWindowView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        TabView(selection: $appState.selectedSettingsTab) {
            generalTab
                .tabItem {
                    Label("常规", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            mountOptionsTab
                .tabItem {
                    Label("挂载选项", systemImage: "slider.horizontal.3")
                }
                .tag(SettingsTab.mountOptions)

            environmentTab
                .tabItem {
                    Label("环境与免密", systemImage: "checkmark.shield")
                }
                .tag(SettingsTab.environment)

            logsTab
                .tabItem {
                    Label("运行日志", systemImage: "doc.text.magnifyingglass")
                }
                .tag(SettingsTab.logs)
        }
        .padding(16)
        .frame(width: 560, height: 460)
        .onAppear {
            appState.refreshEnvironment()
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("启动与自动化") {
                Toggle("开机自动启动 NTFSBuddy", isOn: Binding(
                    get: { appState.launchAtLoginEnabled },
                    set: { appState.setLaunchAtLogin($0) }
                ))

                Toggle("插入 NTFS 磁盘时自动切换为可读写", isOn: $appState.settings.autoMountNTFSReadWrite)

                Toggle("挂载为可读写后自动在访达中打开", isOn: $appState.settings.openFinderAfterMount)

                Toggle("挂载与安全推出时发送系统通知", isOn: $appState.settings.notifyOnDiskEvents)
            }

            Section("显示与退出行为") {
                Toggle("在菜单栏列表中一并显示其他外接磁盘（exFAT / APFS 等）", isOn: $appState.settings.showNonNTFSExternalDisks)

                Toggle("退出 NTFSBuddy 时自动卸载已挂载的 NTFS 磁盘", isOn: $appState.settings.unmountManagedDisksOnQuit)
                Text("建议关闭此项：退出菜单栏界面时保持硬盘继续可用，避免误退导致正在拷贝的文件中断。下次打开 NTFSBuddy 会自动重新接管。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Mount Options Tab

    private var mountOptionsTab: some View {
        Form {
            Section("FUSE-T 挂载后端") {
                Picker("挂载方式", selection: $appState.settings.mountOptions.backend) {
                    ForEach(FuseBackend.allCases) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }
                if appState.settings.mountOptions.backend == .fskit {
                    Text("FSKit 为苹果原生本地文件系统扩展，彻底告别 127.0.0.1 网络盘弹窗与 macOS 26 NFS 内核重启 Bug。首次使用需在「环境与免密」中安装并启用官方签名的 fuse-t.app。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if appState.settings.mountOptions.backend == .nfs {
                    Text("⚠️ 警告：macOS 26 自带 NFS 内核驱动存在已知 Bug（FB23527406），在访达中移动文件可能触发整机重启。强烈建议改用 FSKit 或 SMB。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("SMB 模式通过本地回环映射挂载，可绕开 macOS 26 NFS 内核崩溃，适合 macOS 14–15 或暂未启用 FSKit 时使用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("兼容性与防踩坑参数") {
                Toggle("UTF-8 NFC 文件名规范化（防止中文/特殊字符插回 Windows 乱码）", isOn: $appState.settings.mountOptions.enableNFC)
                Toggle("阻止生成 ._ 开头的 AppleDouble 垃圾文件（noappledouble）", isOn: $appState.settings.mountOptions.noAppleDouble)
                Toggle("启用扩展属性支持（namedattr，避免访达拷贝报 -36）", isOn: $appState.settings.mountOptions.enableNamedAttr)
                Toggle("禁止创建 Windows 非法文件名字符（windows_names）", isOn: $appState.settings.mountOptions.windowsNames)
                Toggle("不更新文件访问时间以提升速度（noatime）", isOn: $appState.settings.mountOptions.noAccessTime)
            }

            Section {
                HStack {
                    Spacer()
                    Button("恢复推荐默认参数") {
                        appState.settings.mountOptions = .default
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Environment & Passwordless Tab

    private var environmentTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("运行环境自检") {
                    VStack(alignment: .leading, spacing: 8) {
                        statusRow(
                            title: "系统与芯片",
                            value: "\(appState.environmentReport.macOSVersion) · \(appState.environmentReport.architecture)",
                            ok: true
                        )
                        Divider()
                        statusRow(
                            title: "内置 NTFS 引擎（ntfs-3g + FUSE-T）",
                            value: appState.environmentReport.runtimeComplete
                                ? "完整就绪（零外部依赖）"
                                : "缺失：\(appState.environmentReport.missingRuntimeComponents.joined(separator: ", "))",
                            ok: appState.environmentReport.runtimeComplete
                        )
                        Divider()
                        HStack {
                            statusRow(
                                title: "完全磁盘访问权限",
                                value: appState.environmentReport.fullDiskAccessGranted ? "已授权" : "未检测到（可选，如遇读取受限可开启）",
                                ok: appState.environmentReport.fullDiskAccessGranted
                            )
                            Button("前往系统设置") {
                                appState.openFullDiskAccessSettings()
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                if !appState.environmentReport.competingDrivers.isEmpty {
                    GroupBox("检测到可能冲突的第三方 NTFS 工具") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(appState.environmentReport.competingDrivers) { driver in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(driver.name)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(driver.advice)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                        Text(driver.path)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                }

                GroupBox("FSKit 原生本地磁盘扩展（macOS 26+ 强烈推荐）") {
                    VStack(alignment: .leading, spacing: 10) {
                        statusRow(
                            title: "FSKit 扩展状态（org.fuset.fskit-srv.module）",
                            value: appState.environmentReport.fskitStatus.displayText,
                            ok: appState.environmentReport.fskitStatus == .ready
                        )

                        Text("使用 FUSE-T 官方 Apple Developer ID 签名的 fuse-t.app，在 macOS 26 上以原生本地磁盘形式挂载，彻底告别 127.0.0.1 网络服务器弹窗和苹果 NFS 内核重启 Bug。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            if appState.environmentReport.fskitStatus == .notInstalled {
                                Button("一键安装 fuse-t.app") {
                                    Task { await appState.installFSKitExtension() }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(appState.isInstallingFSKit || !appState.environmentReport.hasBundledFSKitApp)
                            } else if appState.environmentReport.fskitStatus == .installedNotEnabled {
                                Button("打开「文件系统扩展」设置") {
                                    appState.openFileSystemExtensionsSettings()
                                }
                                .buttonStyle(.borderedProminent)
                            }

                            if appState.isInstallingFSKit {
                                ProgressView().controlSize(.small)
                            }

                            Spacer()

                            Button("刷新状态") {
                                appState.refreshEnvironment()
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox("免密自动挂载（可选）") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            statusRow(
                                title: "当前状态",
                                value: appState.environmentReport.passwordlessStatus.displayText,
                                ok: appState.environmentReport.passwordlessStatus == .installedUpToDate
                            )
                        }

                        Text("默认模式下，每次挂载读写都会弹出 macOS 系统密码框。开启免密后，会在系统目录安装受限的 root 挂载辅助脚本并配置仅限该脚本的 sudoers 规则，之后插盘即可静默自动读写；随时可一键彻底移除。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            if appState.environmentReport.passwordlessStatus == .installedUpToDate {
                                Button("关闭并清理免密配置", role: .destructive) {
                                    Task { await appState.disablePasswordlessMode() }
                                }
                                .disabled(appState.isUpdatingPasswordless)
                            } else {
                                Button(appState.environmentReport.passwordlessStatus == .needsUpdate ? "更新免密挂载脚本" : "开启免密自动挂载") {
                                    Task { await appState.enablePasswordlessMode() }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(appState.isUpdatingPasswordless || !appState.environmentReport.runtimeComplete)

                                if appState.environmentReport.passwordlessStatus == .needsUpdate {
                                    Button("移除配置", role: .destructive) {
                                        Task { await appState.disablePasswordlessMode() }
                                    }
                                    .disabled(appState.isUpdatingPasswordless)
                                }
                            }

                            if appState.isUpdatingPasswordless {
                                ProgressView().controlSize(.small)
                            }

                            Spacer()

                            Button("重新检测") {
                                appState.refreshEnvironment()
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Logs Tab

    private var logsTab: some View {
        VStack(spacing: 10) {
            HStack {
                Text("共 \(appState.logs.count) 条记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("复制诊断信息") {
                    appState.copyDiagnosticSummary()
                }
                .controlSize(.small)
                Button("清空") {
                    appState.clearLogs()
                }
                .controlSize(.small)
            }

            if appState.logs.isEmpty {
                ContentUnavailableView("暂无日志", systemImage: "doc.text")
            } else {
                List(appState.logs) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(logColor(entry.level))
                                .frame(width: 7, height: 7)
                            Text(entry.title)
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        if let detail = entry.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }

    private func statusRow(title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(value)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func logColor(_ level: LogLevel) -> Color {
        switch level {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
