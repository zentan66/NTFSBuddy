import AppKit
import Foundation
import NTFSBuddyCore

enum SettingsTab: Hashable {
    case general
    case mountOptions
    case environment
    case logs
}

struct StatusBanner: Identifiable, Equatable {
    let id = UUID()
    let level: LogLevel
    let message: String
}

struct SafetyWarningContext: Identifiable, Equatable {
    let id = UUID()
    let volume: DiskVolume
    let health: VolumeHealth
    let title: String
    let detail: String
}

@MainActor
final class AppState: ObservableObject {
    @Published var volumes: [DiskVolume] = []
    @Published var busyVolumeIDs: Set<String> = []
    @Published var isRefreshing = false
    @Published var isUpdatingPasswordless = false
    @Published var isInstallingFSKit = false
    @Published var settings: AppSettings {
        didSet {
            settingsStore.save(settings)
        }
    }
    @Published var launchAtLoginEnabled = false
    @Published var environmentReport: EnvironmentReport
    @Published var logs: [OperationLogEntry] = []
    @Published var activeBanner: StatusBanner?
    @Published var safetyWarning: SafetyWarningContext?
    @Published var selectedSettingsTab: SettingsTab = .general

    private let settingsStore: AppSettingsStore
    private let mountController: NTFSMountController
    private let environmentChecker: EnvironmentChecker
    private let passwordlessManager: PasswordlessHelperManager
    private let launchAtLoginManager = LaunchAtLoginManager()
    private let notificationHelper = NotificationHelper()

    private var diskMonitor: DiskArbitrationMonitor?
    private var wakeObserver: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?
    private var attemptedAutoMountIDs: Set<String> = []
    private var knownHealthByID: [String: VolumeHealth] = [:]

    init(
        settingsStore: AppSettingsStore = AppSettingsStore(),
        mountController: NTFSMountController = NTFSMountController(),
        environmentChecker: EnvironmentChecker = EnvironmentChecker(),
        passwordlessManager: PasswordlessHelperManager = PasswordlessHelperManager()
    ) {
        self.settingsStore = settingsStore
        self.mountController = mountController
        self.environmentChecker = environmentChecker
        self.passwordlessManager = passwordlessManager
        self.settings = settingsStore.load()
        self.environmentReport = environmentChecker.inspect()
        self.launchAtLoginEnabled = launchAtLoginManager.isEnabled

        appendLog(.info, "NTFSBuddy 已启动", detail: "引擎状态：\(environmentReport.runtimeComplete ? "已就绪" : "缺少组件")")
        startMonitoring()

        Task {
            await refresh(triggerAutoMount: false)
        }
    }

    var ntfsVolumes: [DiskVolume] {
        volumes.filter(\.isNTFS)
    }

    var otherExternalVolumes: [DiskVolume] {
        volumes.filter { !$0.isNTFS }
    }

    var hasWritableNTFSVolume: Bool {
        ntfsVolumes.contains { $0.mountMode == .readWriteManaged }
    }

    var menuBarSymbolName: String {
        if hasWritableNTFSVolume {
            return "externaldrive.fill.badge.checkmark"
        }
        if !ntfsVolumes.isEmpty {
            return "externaldrive.fill"
        }
        return "externaldrive"
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        let monitor = DiskArbitrationMonitor { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleDiskEvent(event)
            }
        }
        monitor.start()
        diskMonitor = monitor

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.refresh(triggerAutoMount: false)
            }
        }
    }

    private func handleDiskEvent(_ event: DiskArbitrationEvent) {
        switch event {
        case .disappeared(let bsd):
            attemptedAutoMountIDs.remove(bsd)
            knownHealthByID.removeValue(forKey: bsd)
        case .appeared, .changed:
            break
        }

        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh(triggerAutoMount: true)
        }
    }

    // MARK: - Refresh

    func refresh(triggerAutoMount: Bool = false) async {
        isRefreshing = true
        defer { isRefreshing = false }

        let fresh = await mountController.refreshVolumes()
        let merged = fresh.map { vol -> DiskVolume in
            if let cachedHealth = knownHealthByID[vol.bsdName] {
                return vol.withHealth(cachedHealth)
            }
            return vol
        }
        volumes = merged
        environmentReport = environmentChecker.inspect()

        // Clean auto-mount tracking for disks that are no longer present
        let activeIDs = Set(merged.map(\.bsdName))
        attemptedAutoMountIDs = attemptedAutoMountIDs.intersection(activeIDs)

        if triggerAutoMount && settings.autoMountNTFSReadWrite {
            await performAutoMountIfNeeded()
        }
    }

    private func performAutoMountIfNeeded() async {
        let candidates = ntfsVolumes.filter { vol in
            vol.mountMode == .readOnlyNative
                && !attemptedAutoMountIDs.contains(vol.bsdName)
                && !busyVolumeIDs.contains(vol.bsdName)
        }

        for volume in candidates {
            attemptedAutoMountIDs.insert(volume.bsdName)
            appendLog(.info, "检测到只读 NTFS 磁盘「\(volume.volumeName)」", detail: "正在按设置自动切换为可读写模式")
            await mountReadWrite(volume)
        }
    }

    // MARK: - Disk Operations

    func mountReadWrite(_ volume: DiskVolume, forceUnsafe: Bool = false) async {
        guard !busyVolumeIDs.contains(volume.bsdName) else { return }
        busyVolumeIDs.insert(volume.bsdName)
        safetyWarning = nil
        defer { busyVolumeIDs.remove(volume.bsdName) }

        appendLog(.info, "正在挂载「\(volume.volumeName)」为可读写", detail: volume.devicePath)

        do {
            let mountPoint = try await mountController.mountReadWrite(
                volume: volume,
                options: settings.mountOptions,
                forceUnsafe: forceUnsafe
            )
            knownHealthByID[volume.bsdName] = .clean
            appendLog(.success, "已开启可读写：\(volume.volumeName)", detail: "挂载路径：\(mountPoint)")
            showBanner(.success, "「\(volume.volumeName)」已挂载为可读写")

            if settings.notifyOnDiskEvents {
                notificationHelper.post(
                    title: "NTFS 磁盘已就绪",
                    body: "「\(volume.volumeName)」现在可以正常读取和写入文件。"
                )
            }

            await refresh(triggerAutoMount: false)

            if settings.openFinderAfterMount {
                mountController.openInFinder(mountPoint: mountPoint)
            }
        } catch let error as BuddyError {
            handleMountError(error, for: volume)
            await refresh(triggerAutoMount: false)
        } catch {
            appendLog(.error, "挂载「\(volume.volumeName)」失败", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
            await refresh(triggerAutoMount: false)
        }
    }

    func mountReadOnly(_ volume: DiskVolume) async {
        guard !busyVolumeIDs.contains(volume.bsdName) else { return }
        busyVolumeIDs.insert(volume.bsdName)
        defer { busyVolumeIDs.remove(volume.bsdName) }

        appendLog(.info, "正在将「\(volume.volumeName)」切回系统只读模式")

        do {
            try await mountController.mountReadOnly(volume: volume)
            appendLog(.success, "已切回只读模式：\(volume.volumeName)")
            showBanner(.info, "「\(volume.volumeName)」已切回系统只读模式")
        } catch {
            appendLog(.error, "切换只读失败：\(volume.volumeName)", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
        await refresh(triggerAutoMount: false)
    }

    func unmount(_ volume: DiskVolume) async {
        guard !busyVolumeIDs.contains(volume.bsdName) else { return }
        busyVolumeIDs.insert(volume.bsdName)
        defer { busyVolumeIDs.remove(volume.bsdName) }

        appendLog(.info, "正在卸载「\(volume.volumeName)」")

        do {
            try await mountController.unmount(volume: volume)
            appendLog(.success, "已卸载：\(volume.volumeName)")
            showBanner(.info, "已卸载「\(volume.volumeName)」")
        } catch {
            appendLog(.error, "卸载失败：\(volume.volumeName)", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
        await refresh(triggerAutoMount: false)
    }

    func safeEject(_ volume: DiskVolume) async {
        guard !busyVolumeIDs.contains(volume.bsdName) else { return }
        busyVolumeIDs.insert(volume.bsdName)
        defer { busyVolumeIDs.remove(volume.bsdName) }

        appendLog(.info, "正在安全刷盘并推出「\(volume.volumeName)」")

        do {
            try await mountController.safeEject(volume: volume)
            attemptedAutoMountIDs.remove(volume.bsdName)
            knownHealthByID.removeValue(forKey: volume.bsdName)
            appendLog(.success, "已安全推出：\(volume.volumeName)", detail: "现在可以安全拔下硬盘")
            showBanner(.success, "「\(volume.volumeName)」已安全推出，可以拔下硬盘")
            if settings.notifyOnDiskEvents {
                notificationHelper.post(
                    title: "已安全推出硬盘",
                    body: "「\(volume.volumeName)」缓存已落盘，可以安全拔出。"
                )
            }
        } catch {
            appendLog(.error, "安全推出失败：\(volume.volumeName)", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
        await refresh(triggerAutoMount: false)
    }

    func openInFinder(_ volume: DiskVolume) {
        guard let mountPoint = volume.mountPoint else { return }
        mountController.openInFinder(mountPoint: mountPoint)
    }

    // MARK: - Settings & Privileges

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginManager.setEnabled(enabled)
            launchAtLoginEnabled = launchAtLoginManager.isEnabled
            appendLog(.info, enabled ? "已开启开机自启" : "已关闭开机自启")
        } catch {
            launchAtLoginEnabled = launchAtLoginManager.isEnabled
            appendLog(.warning, "设置开机自启失败", detail: error.localizedDescription)
            showBanner(.warning, "开机自启仅在打包后的 NTFSBuddy.app 中生效：\(error.localizedDescription)")
        }
    }

    func enablePasswordlessMode() async {
        guard !isUpdatingPasswordless else { return }
        isUpdatingPasswordless = true
        defer { isUpdatingPasswordless = false }

        do {
            try await passwordlessManager.installForCurrentUser()
            environmentReport = environmentChecker.inspect()
            appendLog(.success, "已开启免密自动挂载", detail: "已安装受限 root 挂载脚本")
            showBanner(.success, "免密自动挂载已启用，之后挂载无需重复输密码")
        } catch let error as BuddyError where error == .userCancelledAuthorization {
            appendLog(.info, "用户取消了免密配置授权")
        } catch {
            appendLog(.error, "配置免密挂载失败", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
    }

    func disablePasswordlessMode() async {
        guard !isUpdatingPasswordless else { return }
        isUpdatingPasswordless = true
        defer { isUpdatingPasswordless = false }

        do {
            try await passwordlessManager.uninstall()
            environmentReport = environmentChecker.inspect()
            appendLog(.info, "已关闭并清理免密挂载配置")
            showBanner(.info, "已移除免密挂载配置，后续挂载将弹出系统密码框")
        } catch let error as BuddyError where error == .userCancelledAuthorization {
            appendLog(.info, "用户取消了移除授权")
        } catch {
            appendLog(.error, "移除免密配置失败", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openFileSystemExtensionsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func installFSKitExtension() async {
        guard !isInstallingFSKit else { return }
        isInstallingFSKit = true
        defer { isInstallingFSKit = false }

        do {
            try await environmentChecker.installBundledFSKitApp()
            try? await Task.sleep(nanoseconds: 600_000_000)
            environmentReport = environmentChecker.inspect()
            appendLog(.success, "已安装官方 FUSE-T FSKit 扩展（/Applications/fuse-t.app）", detail: "请在系统设置 → 登录项与扩展 → 文件系统扩展中开启 fuse-t")
            showBanner(.success, "已安装 fuse-t.app！请在弹出的「文件系统扩展」中打开 fuse-t 开关")
            openFileSystemExtensionsSettings()
        } catch let error as BuddyError where error == .userCancelledAuthorization {
            appendLog(.info, "用户取消了 FSKit 扩展安装授权")
        } catch {
            appendLog(.error, "安装 FSKit 扩展失败", detail: error.localizedDescription)
            showBanner(.error, error.localizedDescription)
        }
    }

    func refreshEnvironment() {
        environmentReport = environmentChecker.inspect()
    }

    func clearLogs() {
        logs.removeAll()
    }

    func copyDiagnosticSummary() {
        let lines: [String] = [
            "=== NTFSBuddy 诊断信息 ===",
            "系统：\(environmentReport.macOSVersion) (\(environmentReport.architecture))",
            "内嵌引擎：\(environmentReport.runtimeComplete ? "完整" : "缺失 \(environmentReport.missingRuntimeComponents.joined(separator: ", "))")",
            "引擎路径：\(environmentReport.runtimePath ?? "未知")",
            "免密状态：\(environmentReport.passwordlessStatus.displayText)",
            "冲突驱动：\(environmentReport.competingDrivers.isEmpty ? "无" : environmentReport.competingDrivers.map(\.name).joined(separator: ", "))",
            "当前磁盘数：\(volumes.count)（NTFS：\(ntfsVolumes.count)）",
            "",
            "=== 最近日志 ==="
        ] + logs.prefix(30).map { entry in
            let ts = Self.logTimeFormatter.string(from: entry.timestamp)
            let detail = entry.detail.map { " | \($0)" } ?? ""
            return "[\(ts)] [\(entry.level.rawValue.uppercased())] \(entry.title)\(detail)"
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
        showBanner(.info, "已复制诊断信息到剪贴板")
    }

    func cleanupBeforeTermination() async {
        guard settings.unmountManagedDisksOnQuit else { return }
        let managed = ntfsVolumes.filter { $0.mountMode == .readWriteManaged || $0.mountMode == .readOnlyManaged }
        for vol in managed {
            try? await mountController.unmount(volume: vol)
        }
    }

    // MARK: - Helpers

    private func handleMountError(_ error: BuddyError, for volume: DiskVolume) {
        switch error {
        case .userCancelledAuthorization:
            appendLog(.info, "已取消挂载授权：\(volume.volumeName)")
            showBanner(.info, "已取消管理员授权")
        case .volumeHibernated:
            knownHealthByID[volume.bsdName] = .hibernated
            safetyWarning = SafetyWarningContext(
                volume: volume.withHealth(.hibernated),
                health: .hibernated,
                title: "检测到 Windows 休眠 / 快速启动",
                detail: VolumeHealth.hibernated.warningDetail ?? error.localizedDescription
            )
            appendLog(.warning, error.localizedDescription, detail: error.recoverySuggestion)
        case .volumeDirty:
            knownHealthByID[volume.bsdName] = .dirty
            safetyWarning = SafetyWarningContext(
                volume: volume.withHealth(.dirty),
                health: .dirty,
                title: "检测到 NTFS 脏卷（未安全弹出）",
                detail: VolumeHealth.dirty.warningDetail ?? error.localizedDescription
            )
            appendLog(.warning, error.localizedDescription, detail: error.recoverySuggestion)
        case .volumeCorrupt:
            knownHealthByID[volume.bsdName] = .corrupt
            safetyWarning = SafetyWarningContext(
                volume: volume.withHealth(.corrupt),
                health: .corrupt,
                title: "检测到文件系统元数据异常",
                detail: VolumeHealth.corrupt.warningDetail ?? error.localizedDescription
            )
            appendLog(.error, error.localizedDescription, detail: error.recoverySuggestion)
        default:
            appendLog(.error, error.localizedDescription, detail: error.recoverySuggestion)
            showBanner(.error, error.localizedDescription)
        }
    }

    func showBanner(_ level: LogLevel, _ message: String) {
        activeBanner = StatusBanner(level: level, message: message)
    }

    func appendLog(_ level: LogLevel, _ title: String, detail: String? = nil) {
        let entry = OperationLogEntry(level: level, title: title, detail: detail)
        logs.insert(entry, at: 0)
        if logs.count > 200 {
            logs.removeLast(logs.count - 200)
        }
    }

    private static let logTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
