import Foundation

public enum LogLevel: String, Codable, Sendable {
    case info
    case success
    case warning
    case error
}

public struct OperationLogEntry: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let title: String
    public let detail: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        title: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.title = title
        self.detail = detail
    }
}

public enum BuddyError: LocalizedError, Sendable, Equatable {
    case invalidBSDName(String)
    case missingRuntime(String)
    case fskitExtensionNotReady(FSKitExtensionStatus)
    case userCancelledAuthorization
    case volumeHibernated(volumeName: String)
    case volumeDirty(volumeName: String)
    case volumeCorrupt(volumeName: String)
    case unmountFailed(bsdName: String, reason: String)
    case mountFailed(volumeName: String, reason: String)
    case ejectFailed(volumeName: String, reason: String)
    case helperInstallFailed(String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .invalidBSDName(let name):
            return "无效的磁盘设备名：\(name)"
        case .missingRuntime(let component):
            return "缺少内嵌运行组件：\(component)。请先运行构建脚本编译 ntfs-3g 与 FUSE-T 运行时。"
        case .fskitExtensionNotReady(let status):
            switch status {
            case .unsupportedOS:
                return "当前 macOS 版本不支持 FSKit 后端，请在「设置 → 挂载选项」切换为 SMB 后端。"
            case .notInstalled:
                return "尚未安装 FSKit 原生扩展（fuse-t.app）。请在「设置 → 环境与免密」点击一键安装后再挂载。"
            case .installedNotEnabled:
                return "FSKit 扩展已安装但尚未启用。请在「系统设置 → 通用 → 登录项与扩展 → 文件系统扩展」中打开 fuse-t 开关。"
            case .ready:
                return "FSKit 扩展状态异常，请重试。"
            }
        case .userCancelledAuthorization:
            return "已取消管理员授权，操作未执行。"
        case .volumeHibernated(let volumeName):
            return "「\(volumeName)」处于 Windows 休眠/快速启动状态，已阻止写入以保护数据安全。"
        case .volumeDirty(let volumeName):
            return "「\(volumeName)」存在脏卷标记（上次未安全弹出），已阻止写入。建议先插回 Windows 执行 chkdsk 修复。"
        case .volumeCorrupt(let volumeName):
            return "「\(volumeName)」文件系统元数据异常，已阻止写入。"
        case .unmountFailed(let bsdName, let reason):
            return "卸载 \(bsdName) 失败（可能有程序正在占用磁盘）：\(reason)"
        case .mountFailed(let volumeName, let reason):
            return "挂载「\(volumeName)」失败：\(reason)"
        case .ejectFailed(let volumeName, let reason):
            return "安全推出「\(volumeName)」失败：\(reason)"
        case .helperInstallFailed(let reason):
            return "配置免密挂载失败：\(reason)"
        case .commandFailed(let command, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "命令执行失败（\(command)，退出码 \(exitCode)）"
                : "\(trimmed)（退出码 \(exitCode)）"
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .volumeHibernated:
            return "请将硬盘插回 Windows 电脑，关闭“快速启动”或按住 Shift 点击“关机”，再通过系统托盘安全弹出硬件。目前仍可在 macOS 上以只读方式安全读取文件。"
        case .volumeDirty, .volumeCorrupt:
            return "请先以只读方式备份重要文件，再将硬盘插回 Windows 运行 chkdsk /f 修复文件系统。"
        case .unmountFailed:
            return "请关闭正在访问该磁盘的访达窗口、终端或其他应用后重试。"
        case .missingRuntime:
            return "请在项目目录运行 ./scripts/build-app.sh 重新打包应用。"
        default:
            return nil
        }
    }
}
