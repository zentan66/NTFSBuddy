import Foundation

public enum VolumeMountMode: String, Codable, Sendable, Equatable {
    case unmounted
    case readOnlyNative
    case readWriteManaged
    case readOnlyManaged
    case readWriteOther

    public var isMounted: Bool {
        self != .unmounted
    }

    public var isWritable: Bool {
        self == .readWriteManaged || self == .readWriteOther
    }

    public var displayTitle: String {
        switch self {
        case .unmounted:
            return "未挂载"
        case .readOnlyNative:
            return "只读（系统默认）"
        case .readWriteManaged:
            return "可读写（NTFSBuddy）"
        case .readOnlyManaged:
            return "只读（安全保护）"
        case .readWriteOther:
            return "可读写"
        }
    }
}

public enum VolumeHealth: String, Codable, Sendable, Equatable {
    case unknown
    case clean
    case hibernated
    case dirty
    case corrupt
    case permissionDenied

    public var allowsSafeWrite: Bool {
        self == .clean || self == .unknown
    }

    public var displayTitle: String {
        switch self {
        case .unknown:
            return "未检测"
        case .clean:
            return "状态正常"
        case .hibernated:
            return "Windows 休眠/快速启动"
        case .dirty:
            return "脏卷（未安全弹出）"
        case .corrupt:
            return "文件系统异常"
        case .permissionDenied:
            return "权限不足"
        }
    }

    public var warningDetail: String? {
        switch self {
        case .hibernated:
            return "检测到该 NTFS 磁盘保留了 Windows 休眠或“快速启动”状态。为防止数据损坏，已拒绝以读写模式挂载。请先插回 Windows 电脑并执行完整关机（按住 Shift 点击关机）或安全弹出后再试。"
        case .dirty:
            return "检测到该 NTFS 磁盘存在未提交的日志（脏卷标记），通常是因为上次在 Windows 上直接拔线导致。为保护数据安全，建议先插回 Windows 运行 chkdsk 检查修复，再进行写入。"
        case .corrupt:
            return "检测到 NTFS 文件系统元数据异常，已阻止写入挂载。请优先备份数据，并在 Windows 上运行 chkdsk 修复。"
        case .permissionDenied:
            return "读取磁盘底层状态权限不足。请在“系统设置 → 隐私与安全性 → 完全磁盘访问权限”中授权 NTFSBuddy。"
        case .unknown, .clean:
            return nil
        }
    }
}

public struct DiskVolume: Identifiable, Hashable, Sendable, Codable {
    public var id: String { bsdName }

    public let bsdName: String
    public let wholeDiskBsdName: String
    public let volumeName: String
    public let volumeUUID: String?
    public let filesystemType: String
    public let filesystemUserVisibleName: String
    public let isExternal: Bool
    public let isRemovable: Bool
    public let isInternal: Bool
    public let mountPoint: String?
    public let mountMode: VolumeMountMode
    public let managedPID: Int32?
    public let totalBytes: Int64
    public let availableBytes: Int64?
    public let health: VolumeHealth
    public let mediaName: String?
    public let busProtocol: String?

    public init(
        bsdName: String,
        wholeDiskBsdName: String,
        volumeName: String,
        volumeUUID: String? = nil,
        filesystemType: String,
        filesystemUserVisibleName: String? = nil,
        isExternal: Bool,
        isRemovable: Bool = true,
        isInternal: Bool = false,
        mountPoint: String? = nil,
        mountMode: VolumeMountMode,
        managedPID: Int32? = nil,
        totalBytes: Int64 = 0,
        availableBytes: Int64? = nil,
        health: VolumeHealth = .unknown,
        mediaName: String? = nil,
        busProtocol: String? = nil
    ) {
        self.bsdName = bsdName
        self.wholeDiskBsdName = wholeDiskBsdName
        self.volumeName = volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "未命名磁盘 (\(bsdName))"
            : volumeName
        self.volumeUUID = volumeUUID
        self.filesystemType = filesystemType.lowercased()
        self.filesystemUserVisibleName = filesystemUserVisibleName ?? filesystemType.uppercased()
        self.isExternal = isExternal
        self.isRemovable = isRemovable
        self.isInternal = isInternal
        self.mountPoint = mountPoint
        self.mountMode = mountMode
        self.managedPID = managedPID
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.health = health
        self.mediaName = mediaName
        self.busProtocol = busProtocol
    }

    public var devicePath: String {
        "/dev/\(bsdName)"
    }

    public var wholeDiskDevicePath: String {
        "/dev/\(wholeDiskBsdName)"
    }

    public var isNTFS: Bool {
        let lower = filesystemType.lowercased()
        return lower == "ntfs" || lower.contains("ntfs")
    }

    public var usedBytes: Int64? {
        guard let availableBytes, totalBytes > 0 else { return nil }
        return max(0, totalBytes - availableBytes)
    }

    public var usageFraction: Double {
        guard let usedBytes, totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var formattedTotal: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    public var formattedAvailable: String? {
        guard let availableBytes else { return nil }
        return ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)
    }

    public var formattedUsed: String? {
        guard let usedBytes else { return nil }
        return ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    public func withHealth(_ newHealth: VolumeHealth) -> DiskVolume {
        DiskVolume(
            bsdName: bsdName,
            wholeDiskBsdName: wholeDiskBsdName,
            volumeName: volumeName,
            volumeUUID: volumeUUID,
            filesystemType: filesystemType,
            filesystemUserVisibleName: filesystemUserVisibleName,
            isExternal: isExternal,
            isRemovable: isRemovable,
            isInternal: isInternal,
            mountPoint: mountPoint,
            mountMode: mountMode,
            managedPID: managedPID,
            totalBytes: totalBytes,
            availableBytes: availableBytes,
            health: newHealth,
            mediaName: mediaName,
            busProtocol: busProtocol
        )
    }
}
