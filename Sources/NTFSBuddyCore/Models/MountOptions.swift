import Foundation

public enum FuseBackend: String, Codable, CaseIterable, Sendable, Identifiable {
    case fskit
    case smb
    case nfs

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fskit:
            return "FSKit 原生本地磁盘（推荐，macOS 26+）"
        case .smb:
            return "SMB 本地映射（macOS 14–15 推荐）"
        case .nfs:
            return "NFSv4（旧版兼容，macOS 26 移动文件有系统重启风险）"
        }
    }

    public static var recommendedDefault: FuseBackend {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            return .fskit
        }
        return .smb
    }
}

public struct MountOptions: Codable, Equatable, Sendable {
    public var backend: FuseBackend
    public var enableNFC: Bool
    public var noAppleDouble: Bool
    public var enableNamedAttr: Bool
    public var windowsNames: Bool
    public var noAccessTime: Bool
    public var allowOther: Bool
    public var readOnly: Bool
    public var location: String
    public var rwSizeBytes: Int

    public static let `default` = MountOptions(
        backend: .recommendedDefault,
        enableNFC: true,
        noAppleDouble: true,
        enableNamedAttr: true,
        windowsNames: true,
        noAccessTime: true,
        allowOther: true,
        readOnly: false,
        location: "127.0.0.1",
        rwSizeBytes: 1_048_576
    )

    public init(
        backend: FuseBackend = .recommendedDefault,
        enableNFC: Bool = true,
        noAppleDouble: Bool = true,
        enableNamedAttr: Bool = true,
        windowsNames: Bool = true,
        noAccessTime: Bool = true,
        allowOther: Bool = true,
        readOnly: Bool = false,
        location: String = "127.0.0.1",
        rwSizeBytes: Int = 1_048_576
    ) {
        self.backend = backend
        self.enableNFC = enableNFC
        self.noAppleDouble = noAppleDouble
        self.enableNamedAttr = enableNamedAttr
        self.windowsNames = windowsNames
        self.noAccessTime = noAccessTime
        self.allowOther = allowOther
        self.readOnly = readOnly
        self.location = location
        self.rwSizeBytes = rwSizeBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.backend = try c.decodeIfPresent(FuseBackend.self, forKey: .backend) ?? .recommendedDefault
        self.enableNFC = try c.decodeIfPresent(Bool.self, forKey: .enableNFC) ?? true
        self.noAppleDouble = try c.decodeIfPresent(Bool.self, forKey: .noAppleDouble) ?? true
        self.enableNamedAttr = try c.decodeIfPresent(Bool.self, forKey: .enableNamedAttr) ?? true
        self.windowsNames = try c.decodeIfPresent(Bool.self, forKey: .windowsNames) ?? true
        self.noAccessTime = try c.decodeIfPresent(Bool.self, forKey: .noAccessTime) ?? true
        self.allowOther = try c.decodeIfPresent(Bool.self, forKey: .allowOther) ?? true
        self.readOnly = try c.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        self.location = try c.decodeIfPresent(String.self, forKey: .location) ?? "127.0.0.1"
        self.rwSizeBytes = try c.decodeIfPresent(Int.self, forKey: .rwSizeBytes) ?? 1_048_576
    }

    public func buildNtfs3gOptions(
        volumeName: String,
        uid: uid_t,
        gid: gid_t,
        forceReadOnly: Bool = false
    ) -> String {
        var opts: [String] = []

        opts.append("uid=\(uid)")
        opts.append("gid=\(gid)")
        opts.append("dmask=0022")
        opts.append("fmask=0133")
        opts.append("big_writes")

        let safeVolName = Self.sanitizeVolumeNameForMountOption(volumeName)
        opts.append("volname=\(safeVolName)")
        opts.append("backend=\(backend.rawValue)")

        // Only loopback network backends (nfs/smb) use location and NFS rwsize
        if backend != .fskit {
            let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
            opts.append("location=\(trimmedLocation.isEmpty ? "127.0.0.1" : trimmedLocation)")
            if backend == .nfs {
                let clampedRWSize = max(65_536, rwSizeBytes)
                opts.append("rwsize=\(clampedRWSize)")
            }
        }

        if allowOther {
            opts.append("allow_other")
        }
        if enableNFC {
            opts.append("nfc")
        }
        if enableNamedAttr {
            // Pair namedattr with streams_interface=openxattr to prevent Finder error 100093 (ENOATTR).
            opts.append("streams_interface=openxattr")
            opts.append("namedattr")
            if noAppleDouble {
                opts.append("noappledouble")
            }
        } else {
            opts.append("streams_interface=none")
            opts.append("nonamedattr")
        }
        if windowsNames {
            opts.append("windows_names")
        }
        if noAccessTime {
            opts.append("noatime")
        }
        if readOnly || forceReadOnly {
            opts.append("ro")
        }

        return opts.joined(separator: ",")
    }

    public static func isValidBSDName(_ bsdName: String) -> Bool {
        guard !bsdName.isEmpty, bsdName.count <= 24 else { return false }
        let pattern = #"^disk[0-9]+(s[0-9]+)?$"#
        return bsdName.range(of: pattern, options: .regularExpression) != nil
    }

    public static func sanitizeVolumeNameForFolder(_ rawName: String, fallbackBSDName: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/:\\\0\n\r\t")
        let cleaned = rawName
            .components(separatedBy: disallowed)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "NTFS_\(fallbackBSDName)"
        }
        return String(cleaned.prefix(64))
    }

    public static func sanitizeVolumeNameForMountOption(_ rawName: String) -> String {
        let disallowed = CharacterSet(charactersIn: ",/\\\0\n\r\t\"'")
        let cleaned = rawName
            .components(separatedBy: disallowed)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return cleaned.isEmpty ? "NTFS" : String(cleaned.prefix(64))
    }

    public static func resolveAvailableMountPoint(
        volumeName: String,
        fallbackBSDName: String,
        existingMountPoints: Set<String>,
        baseDirectory: String = "/Volumes",
        pathExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let baseName = sanitizeVolumeNameForFolder(volumeName, fallbackBSDName: fallbackBSDName)
        let primary = "\(baseDirectory)/\(baseName)"
        if !existingMountPoints.contains(primary) && !pathExists(primary) {
            return primary
        }
        for suffix in 1...99 {
            let candidate = "\(baseDirectory)/\(baseName) \(suffix)"
            if !existingMountPoints.contains(candidate) && !pathExists(candidate) {
                return candidate
            }
        }
        return "\(baseDirectory)/NTFS_\(fallbackBSDName)"
    }
}
