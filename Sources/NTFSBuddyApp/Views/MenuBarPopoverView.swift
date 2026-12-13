import AppKit
import NTFSBuddyCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if !appState.environmentReport.runtimeComplete {
                runtimeMissingStrip
            }

            if appState.settings.mountOptions.backend == .fskit && appState.environmentReport.fskitStatus != .ready {
                fskitSetupStrip
            }

            if !appState.environmentReport.competingDrivers.isEmpty {
                competingDriverStrip
            }

            if let warning = appState.safetyWarning {
                safetyWarningCard(warning)
            }

            if let banner = appState.activeBanner {
                bannerView(banner)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ntfsSection

                    if appState.settings.showNonNTFSExternalDisks && !appState.otherExternalVolumes.isEmpty {
                        otherExternalSection
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 380)

            Divider()
            footerBar
        }
        .frame(width: 375)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.fill.badge.checkmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(appState.hasWritableNTFSVolume ? .green : .accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("NTFSBuddy")
                    .font(.system(size: 14, weight: .semibold))
                Text(subtitleText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await appState.refresh(triggerAutoMount: false) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(appState.isRefreshing ? 360 : 0))
                    .animation(
                        appState.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                        value: appState.isRefreshing
                    )
            }
            .buttonStyle(.borderless)
            .help("刷新磁盘列表")

            Button {
                openSettings(tab: .general)
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("打开设置与环境自检")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var subtitleText: String {
        let count = appState.ntfsVolumes.count
        let rwCount = appState.ntfsVolumes.filter { $0.mountMode == .readWriteManaged }.count
        if count == 0 {
            return "内置 FUSE-T + ntfs-3g 引擎就绪"
        }
        return "发现 \(count) 个 NTFS 卷 · \(rwCount) 个可读写"
    }

    // MARK: - Strips & Alerts

    private var runtimeMissingStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text("缺少内嵌挂载引擎，请检查打包状态")
                .font(.system(size: 11))
            Spacer()
            Button("查看") {
                openSettings(tab: .environment)
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.1))
    }

    private var fskitSetupStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension.fill")
                .foregroundStyle(.blue)
                .font(.system(size: 12))
            Text(
                appState.environmentReport.fskitStatus == .notInstalled
                    ? "当前使用 FSKit 原生模式，需先安装 fuse-t 扩展"
                    : "请在「文件系统扩展」中开启 fuse-t 开关"
            )
            .font(.system(size: 11))
            .lineLimit(2)
            Spacer()
            if appState.environmentReport.fskitStatus == .notInstalled {
                Button("一键安装") {
                    Task { await appState.installFSKitExtension() }
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            } else {
                Button("去开启") {
                    appState.openFileSystemExtensionsSettings()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.blue.opacity(0.1))
    }

    private var competingDriverStrip: some View {
        let names = appState.environmentReport.competingDrivers.map(\.name).joined(separator: "、")
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))
            Text("检测到 \(names)，使用前建议退出以避免抢盘冲突")
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer()
            Button("详情") {
                openSettings(tab: .environment)
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.1))
    }

    private func safetyWarningCard(_ warning: SafetyWarningContext) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .foregroundStyle(.orange)
                Text(warning.title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    appState.safetyWarning = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
            }

            Text(warning.detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("保持只读（推荐）") {
                    appState.safetyWarning = nil
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if let mp = warning.volume.mountPoint, !mp.isEmpty {
                    Button("打开只读目录") {
                        appState.openInFinder(warning.volume)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func bannerView(_ banner: StatusBanner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: bannerIcon(for: banner.level))
                .foregroundStyle(bannerColor(for: banner.level))
                .font(.system(size: 12))

            Text(banner.message)
                .font(.system(size: 11))
                .lineLimit(2)

            Spacer()

            Button {
                appState.activeBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(bannerColor(for: banner.level).opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: - Sections

    private var ntfsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NTFS 磁盘")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            if appState.ntfsVolumes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text("暂未检测到 NTFS 硬盘")
                        .font(.system(size: 13, weight: .medium))
                    Text("插入 Windows 格式的移动硬盘或 U 盘后会自动出现在这里，点击即可开启读写。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .padding(.horizontal, 14)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                )
            } else {
                ForEach(appState.ntfsVolumes) { volume in
                    VolumeRowView(
                        volume: volume,
                        isBusy: appState.busyVolumeIDs.contains(volume.bsdName),
                        onMountRW: { Task { await appState.mountReadWrite(volume) } },
                        onMountRO: { Task { await appState.mountReadOnly(volume) } },
                        onOpenFinder: { appState.openInFinder(volume) },
                        onUnmount: { Task { await appState.unmount(volume) } },
                        onEject: { Task { await appState.safeEject(volume) } }
                    )
                }
            }
        }
    }

    private var otherExternalSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("其他外接磁盘")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            ForEach(appState.otherExternalVolumes) { volume in
                VolumeRowView(
                    volume: volume,
                    isBusy: appState.busyVolumeIDs.contains(volume.bsdName),
                    onMountRW: {},
                    onMountRO: {},
                    onOpenFinder: { appState.openInFinder(volume) },
                    onUnmount: { Task { await appState.unmount(volume) } },
                    onEject: { Task { await appState.safeEject(volume) } }
                )
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle("插盘自动开启读写", isOn: $appState.settings.autoMountNTFSReadWrite)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 12))

                Spacer()

                if appState.environmentReport.passwordlessStatus != .installedUpToDate {
                    Button("配置免密") {
                        openSettings(tab: .environment)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                } else {
                    Label("免密已就绪", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.green)
                }
            }

            HStack {
                Button("环境自检") {
                    openSettings(tab: .environment)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

                Text("·").foregroundStyle(.quaternary)

                Button("日志") {
                    openSettings(tab: .logs)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

                Spacer()

                Button("退出 NTFSBuddy") {
                    Task {
                        await appState.cleanupBeforeTermination()
                        NSApp.terminate(nil)
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func openSettings(tab: SettingsTab) {
        appState.selectedSettingsTab = tab
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func bannerIcon(for level: LogLevel) -> String {
        switch level {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func bannerColor(for level: LogLevel) -> Color {
        switch level {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
