import Foundation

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
    public let competingDrivers: [CompetingDriverWarning]
    public let fullDiskAccessGranted: Bool

    public init(
        macOSVersion: String,
        architecture: String,
        runtimeComplete: Bool,
        missingRuntimeComponents: [String],
        runtimePath: String?,
        passwordlessStatus: PasswordlessStatus,
        competingDrivers: [CompetingDriverWarning],
        fullDiskAccessGranted: Bool
    ) {
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.runtimeComplete = runtimeComplete
        self.missingRuntimeComponents = missingRuntimeComponents
        self.runtimePath = runtimePath
        self.passwordlessStatus = passwordlessStatus
        self.competingDrivers = competingDrivers
        self.fullDiskAccessGranted = fullDiskAccessGranted
    }
}

public struct EnvironmentChecker: Sendable {
    private let runtimeLocator: RuntimeLocator
    private let passwordlessManager: PasswordlessHelperManager

    public init(
        runtimeLocator: RuntimeLocator = RuntimeLocator(),
        passwordlessManager: PasswordlessHelperManager = PasswordlessHelperManager()
    ) {
        self.runtimeLocator = runtimeLocator
        self.passwordlessManager = passwordlessManager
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
            competingDrivers: Self.detectCompetingNTFSDrivers(),
            fullDiskAccessGranted: Self.checkFullDiskAccess()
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

    /// Lightweight read-only probe for Full Disk Access permission.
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
