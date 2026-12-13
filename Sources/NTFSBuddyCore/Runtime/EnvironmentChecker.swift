import Foundation

public enum FSKitExtensionStatus: String, Sendable, Equatable {
    case unsupportedOS
    case notInstalled
    case installedNotEnabled
    case ready

    public var displayText: String {
        switch self {
        case .unsupportedOS:
            return "当前 macOS 版本低于 26，暂不支持 FSKit（建议使用 SMB 后端）"
        case .notInstalled:
            return "未安装（点击安装官方签名版 fuse-t.app）"
        case .installedNotEnabled:
            return "已安装，请在「系统设置 → 登录项与扩展 → 文件系统扩展」中开启 fuse-t"
        case .ready:
            return "已就绪（原生本地磁盘挂载，不走 127.0.0.1 网络映射）"
        }
    }
}

public struct CompetingDriverWarning: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let path: String
    public let advice: String

    public init(name: String, path: String, advice: String) {
        self.name = name
        self.path = path
        self.advice = advice
    }
}

public struct EnvironmentReport: Sendable, Equatable {
    public let macOSVersion: String
    public let architecture: String
    public let runtimeComplete: Bool
    public let missingRuntimeComponents: [String]
    public let runtimePath: String?
    public let passwordlessStatus: PasswordlessStatus
    public let fskitStatus: FSKitExtensionStatus
    public let hasBundledFSKitApp: Bool
    public let competingDrivers: [CompetingDriverWarning]
    public let fullDiskAccessGranted: Bool

    public init(
        macOSVersion: String,
        architecture: String,
        runtimeComplete: Bool,
        missingRuntimeComponents: [String],
        runtimePath: String?,
        passwordlessStatus: PasswordlessStatus,
        fskitStatus: FSKitExtensionStatus,
        hasBundledFSKitApp: Bool,
        competingDrivers: [CompetingDriverWarning],
        fullDiskAccessGranted: Bool
    ) {
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.runtimeComplete = runtimeComplete
        self.missingRuntimeComponents = missingRuntimeComponents
        self.runtimePath = runtimePath
        self.passwordlessStatus = passwordlessStatus
        self.fskitStatus = fskitStatus
        self.hasBundledFSKitApp = hasBundledFSKitApp
        self.competingDrivers = competingDrivers
        self.fullDiskAccessGranted = fullDiskAccessGranted
    }
}

public struct EnvironmentChecker: Sendable {
    public static let installedFSKitAppPath = "/Applications/fuse-t.app"
    public static let fskitExtensionBundleID = "org.fuset.fskit-srv.module"

    private let runtimeLocator: RuntimeLocator
    private let passwordlessManager: PasswordlessHelperManager
    private let runner: any CommandExecuting

    public init(
        runtimeLocator: RuntimeLocator = RuntimeLocator(),
        passwordlessManager: PasswordlessHelperManager = PasswordlessHelperManager(),
        runner: any CommandExecuting = ShellRunner()
    ) {
        self.runtimeLocator = runtimeLocator
        self.passwordlessManager = passwordlessManager
        self.runner = runner
    }

    public func inspect() -> EnvironmentReport {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "Apple Silicon (arm64)"
        #else
        let arch = "Intel (x86_64)"
        #endif

        let runtime = runtimeLocator.locate()
        let missing = runtime?.missingComponents ?? ["ntfs-3g", "go-nfsv4", "libfuse-t.dylib"]
        let complete = runtime?.isComplete ?? false

        return EnvironmentReport(
            macOSVersion: osVersion,
            architecture: arch,
            runtimeComplete: complete,
            missingRuntimeComponents: missing,
            runtimePath: runtime?.runtimeRoot.path,
            passwordlessStatus: passwordlessManager.status(),
            fskitStatus: Self.checkFSKitExtensionStatus(),
            hasBundledFSKitApp: runtime?.fskitApp != nil,
            competingDrivers: Self.detectCompetingNTFSDrivers(),
            fullDiskAccessGranted: Self.checkFullDiskAccess()
        )
    }

    public static func checkFSKitExtensionStatus(
        fileManager: FileManager = .default
    ) -> FSKitExtensionStatus {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 else {
            return .unsupportedOS
        }
        guard fileManager.fileExists(atPath: installedFSKitAppPath) else {
            return .notInstalled
        }

        // Check `pluginkit -m -v -i org.fuset.fskit-srv.module` to see whether the user enabled the extension
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-m", "-v", "-i", fskitExtensionBundleID]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            for line in out.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("+") && trimmed.contains(fskitExtensionBundleID) {
                    return .ready
                }
            }
            return .installedNotEnabled
        } catch {
            return .installedNotEnabled
        }
    }

    /// Installs the official Developer-ID-signed `fuse-t.app` bundled in runtime into `/Applications/fuse-t.app`
    /// and launches it briefly so macOS ExtensionKit registers the FSKit file system module.
    /// Only invoked when the user explicitly clicks the Install button in the UI.
    public func installBundledFSKitApp() async throws {
        let runtime = try runtimeLocator.locateOrThrow()
        guard let bundledApp = runtime.fskitApp else {
            throw BuddyError.missingRuntime("fuse-t.app (FSKit 扩展)")
        }

        let src = ShellRunner.shellQuote(bundledApp.path)
        let dst = ShellRunner.shellQuote(Self.installedFSKitAppPath)

        // Try direct user copy first (works for admin users in /Applications), fall back to admin prompt
        let directRes = await runner.run(
            executable: "/bin/bash",
            arguments: ["-c", "rm -rf \(dst) && /usr/bin/ditto \(src) \(dst) && /usr/bin/xattr -cr \(dst) 2>/dev/null || true"],
            environment: nil
        )

        if !directRes.isSuccess {
            let adminScript = """
            set -euo pipefail
            rm -rf \(dst)
            /usr/bin/ditto \(src) \(dst)
            /usr/bin/xattr -cr \(dst) 2>/dev/null || true
            """
            let adminRes = try await runner.runAsAdministrator(
                shellCommand: adminScript,
                prompt: "NTFSBuddy 需要管理员权限以将官方签名的 FUSE-T FSKit 扩展安装到「应用程序」目录。"
            )
            if !adminRes.isSuccess {
                throw BuddyError.helperInstallFailed(adminRes.combinedOutput)
            }
        }

        // Register FskitSrvModule.appex with LaunchServices & ExtensionKit
        _ = await runner.run(
            executable: "/usr/bin/open",
            arguments: ["-g", Self.installedFSKitAppPath],
            environment: nil
        )
        _ = await runner.run(
            executable: "/usr/bin/pluginkit",
            arguments: ["-a", "\(Self.installedFSKitAppPath)/Contents/Extensions/FskitSrvModule.appex"],
            environment: nil
        )
    }

    public static func detectCompetingNTFSDrivers(
        fileManager: FileManager = .default
    ) -> [CompetingDriverWarning] {
        let knownDrivers: [(name: String, path: String)] = [
            ("iBoysoft NTFS", "/Library/Filesystems/iboysoft_NTFS.fs"),
            ("Paragon NTFS", "/Library/Filesystems/ufsd_NTFS.fs"),
            ("Tuxera NTFS", "/Library/Filesystems/tuxera_ntfs.fs"),
            ("EaseUS / Hasleo NTFS", "/Library/Filesystems/easeus_ntfs.fs")
        ]

        var warnings: [CompetingDriverWarning] = []
        for item in knownDrivers {
            if fileManager.fileExists(atPath: item.path) {
                warnings.append(
                    CompetingDriverWarning(
                        name: item.name,
                        path: item.path,
                        advice: "检测到系统装有 \(item.name)。使用 NTFSBuddy 挂载前请先退出或关闭其自动挂载功能，避免两个工具争抢同一块硬盘。"
                    )
                )
            }
        }
        return warnings
    }

    public static func checkFullDiskAccess() -> Bool {
        let protectedPath = NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"
        let altPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        if FileManager.default.isReadableFile(atPath: altPath) {
            return true
        }
        if FileManager.default.fileExists(atPath: protectedPath) {
            return FileManager.default.isReadableFile(atPath: protectedPath)
        }
        return false
    }
}
