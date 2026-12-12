import CryptoKit
import Foundation

public enum PasswordlessStatus: String, Sendable, Equatable {
    case notInstalled
    case installedUpToDate
    case needsUpdate

    public var displayText: String {
        switch self {
        case .notInstalled:
            return "未开启（挂载时弹出系统密码框）"
        case .installedUpToDate:
            return "已开启（插盘可静默自动挂载）"
        case .needsUpdate:
            return "辅助脚本版本过旧，建议点击更新"
        }
    }
}

/// Manages optional user-approved installation of a strictly scoped root-owned mount helper
/// and `/etc/sudoers.d/ntfsbuddy` rule so users don't get prompted for an admin password every time.
///
/// NOTE: Nothing on the system is ever touched automatically. System paths are only modified
/// when the user explicitly clicks "开启免密自动挂载" or "关闭免密自动挂载" in Settings.
public struct PasswordlessHelperManager: Sendable {
    public static let installedHelperDir = "/Library/Application Support/NTFSBuddy"
    public static let installedHelperPath = "/Library/Application Support/NTFSBuddy/ntfsbuddy-helper.sh"
    public static let sudoersFilePath = "/etc/sudoers.d/ntfsbuddy"

    private let runner: any CommandExecuting
    private let runtimeLocator: RuntimeLocator

    public init(
        runner: any CommandExecuting = ShellRunner(),
        runtimeLocator: RuntimeLocator = RuntimeLocator()
    ) {
        self.runner = runner
        self.runtimeLocator = runtimeLocator
    }

    public func status() -> PasswordlessStatus {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.installedHelperPath),
              fm.fileExists(atPath: Self.sudoersFilePath)
        else {
            return .notInstalled
        }

        guard let bundledHelper = runtimeLocator.locate()?.helperScript,
              let bundledHash = Self.sha256Hex(ofFileAt: bundledHelper.path),
              let installedHash = Self.sha256Hex(ofFileAt: Self.installedHelperPath)
        else {
            return .needsUpdate
        }

        return bundledHash == installedHash ? .installedUpToDate : .needsUpdate
    }

    public func installForCurrentUser() async throws {
        let runtime = try runtimeLocator.locateOrThrow()
        let username = NSUserName()
        guard !username.isEmpty, username.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw BuddyError.helperInstallFailed("无法识别当前用户名：\(username)")
        }

        let sourceHelper = ShellRunner.shellQuote(runtime.helperScript.path)
        let destDir = ShellRunner.shellQuote(Self.installedHelperDir)
        let destHelper = ShellRunner.shellQuote(Self.installedHelperPath)
        let sudoersPath = ShellRunner.shellQuote(Self.sudoersFilePath)

        // Escape space inside sudoers command path with backslash per sudoers(5) syntax
        let sudoersRule = "\(username) ALL=(root) NOPASSWD: /Library/Application\\ Support/NTFSBuddy/ntfsbuddy-helper.sh *"
        let quotedRule = ShellRunner.shellQuote(sudoersRule)

        let script = """
        set -euo pipefail
        mkdir -p \(destDir)
        cp \(sourceHelper) \(destHelper)
        chown root:wheel \(destDir) \(destHelper)
        chmod 755 \(destDir) \(destHelper)
        tmp_sudoers=$(/usr/bin/mktemp /tmp/ntfsbuddy-sudoers.XXXXXX)
        printf '%s\\n' \(quotedRule) > "$tmp_sudoers"
        chmod 440 "$tmp_sudoers"
        /usr/sbin/visudo -cf "$tmp_sudoers"
        chown root:wheel "$tmp_sudoers"
        mv "$tmp_sudoers" \(sudoersPath)
        """

        let result = try await runner.runAsAdministrator(
            shellCommand: script,
            prompt: "NTFSBuddy 需要管理员权限以配置免密挂载辅助脚本（仅授权 NTFSBuddy 的挂载命令）。"
        )

        if !result.isSuccess {
            throw BuddyError.helperInstallFailed(result.combinedOutput)
        }
    }

    public func uninstall() async throws {
        let destDir = ShellRunner.shellQuote(Self.installedHelperDir)
        let sudoersPath = ShellRunner.shellQuote(Self.sudoersFilePath)
        let script = """
        set -euo pipefail
        rm -f \(sudoersPath)
        rm -rf \(destDir)
        """

        let result = try await runner.runAsAdministrator(
            shellCommand: script,
            prompt: "NTFSBuddy 需要管理员权限以移除免密挂载配置与辅助脚本。"
        )

        if !result.isSuccess {
            throw BuddyError.helperInstallFailed(result.combinedOutput)
        }
    }

    public static func sha256Hex(ofFileAt path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
