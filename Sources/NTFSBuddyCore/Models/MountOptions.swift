import Foundation

public enum FuseBackend: String, Codable, CaseIterable, Sendable, Identifiable {
    case nfs
    case smb

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nfs:
            return "NFSv4（推荐，默认）"
        case .smb:
            return "SMB（兼容备用）"
        }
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
        backend: .nfs,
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
        backend: FuseBackend = .nfs,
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

    // Custom Codable decoding so saved settings from v1 without rwSizeBytes upgrade seamlessly
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.backend = try c.decodeIfPresent(FuseBackend.self, forKey: .backend) ?? .nfs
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

        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        opts.append("location=\(trimmedLocation.isEmpty ? "127.0.0.1" : trimmedLocation)")
        opts.append("backend=\(backend.rawValue)")

        // Set 1 MiB NFSv4 read/write chunk size instead of macOS default 32 KiB to saturate USB3 HDD/SSD bandwidth
        let clampedRWSize = max(65_536, rwSizeBytes)
        opts.append("rwsize=\(clampedRWSize)")

        if allowOther {
            opts.append("allow_other")
        }
        if enableNFC {
            opts.append("nfc")
        }
        if enableNamedAttr {
            // CRITICAL: ntfs-3g defaults to streams_interface=none on macOS unless explicitly enabled;
            // pairing namedattr with streams_interface=openxattr avoids Finder error 100093 (ENOATTR).
            opts.append("streams_interface=openxattr")
            opts.append("namedattr")
            if noAppleDouble {
                opts.append("noappledouble")
            }
        } else {
            // When namedattr is disabled, allow AppleDouble fallback so Finder copyfile() doesn't fail with EPERM.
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
