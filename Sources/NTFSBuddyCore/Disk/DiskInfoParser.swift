import Foundation

public struct MountTableEntry: Sendable, Equatable {
    public let deviceSource: String
    public let mountPoint: String
    public let filesystemType: String
    public let options: [String]

    public init(deviceSource: String, mountPoint: String, filesystemType: String, options: [String]) {
        self.deviceSource = deviceSource
        self.mountPoint = mountPoint
        self.filesystemType = filesystemType
        self.options = options
    }

    public var isReadOnly: Bool {
        options.contains("read-only") || options.contains("rdonly")
    }
}

public struct ManagedNTFSProcess: Sendable, Equatable {
    public let pid: Int32
    public let bsdName: String
    public let mountPoint: String
    public let isReadOnly: Bool
    public let volumeNameHint: String?

    public init(
        pid: Int32,
        bsdName: String,
        mountPoint: String,
        isReadOnly: Bool,
        volumeNameHint: String? = nil
    ) {
        self.pid = pid
        self.bsdName = bsdName
        self.mountPoint = mountPoint
        self.isReadOnly = isReadOnly
        self.volumeNameHint = volumeNameHint
    }
}

public struct DiskInfoParser: Sendable {
    public init() {}

    /// Extracts candidate BSD partition identifiers from `diskutil list -plist` output.
    public static func parseDiskListPlist(_ data: Data) throws -> [String] {
        guard let root = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            return []
        }

        guard let wholeDisks = root["AllDisksAndPartitions"] as? [[String: Any]] else {
            return []
        }

        let ignoredContents: Set<String> = [
            "EFI",
            "Apple_APFS_ISC",
            "Apple_APFS_Recovery",
            "Apple_Boot",
            "Apple_KernelCoreDump",
            "Microsoft Reserved",
            "GUID_partition_scheme",
            "FDisk_partition_scheme",
            "Apple_partition_scheme",
            "Apple_partition_map"
        ]

        var result: [String] = []
        var seen: Set<String> = []

        func appendIfValid(_ bsd: String?) {
            guard let bsd, !bsd.isEmpty, !seen.contains(bsd) else { return }
            seen.insert(bsd)
            result.append(bsd)
        }

        for disk in wholeDisks {
            let wholeId = disk["DeviceIdentifier"] as? String
            let partitions = disk["Partitions"] as? [[String: Any]] ?? []
            let apfsVolumes = disk["APFSVolumes"] as? [[String: Any]] ?? []

            if partitions.isEmpty && apfsVolumes.isEmpty {
                // Superfloppy USB drives or raw NTFS disk images have no partition table
                appendIfValid(wholeId)
                continue
            }

            for part in partitions {
                let content = part["Content"] as? String ?? ""
                if ignoredContents.contains(content) || content == "Apple_APFS" {
                    continue
                }
                appendIfValid(part["DeviceIdentifier"] as? String)
            }

            for apfs in apfsVolumes {
                appendIfValid(apfs["DeviceIdentifier"] as? String)
            }
        }

        return result
    }

    /// Parses `/sbin/mount` output lines like:
    /// `/dev/disk4s1 on /Volumes/My Disk (ntfs, local, nodev, nosuid, read-only, noowners)`
    /// `127.0.0.1:/ on /Volumes/My Disk (nfs, nodev, nosuid, mounted by niko)`
    public static func parseMountTable(_ output: String) -> [MountTableEntry] {
        var entries: [MountTableEntry] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            guard let onRange = line.range(of: " on "),
                  let lastOpenParen = line.lastIndex(of: "("),
                  line.hasSuffix(")"),
                  lastOpenParen > onRange.upperBound
            else {
                continue
            }

            let source = String(line[..<onRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let mountPoint = String(line[onRange.upperBound..<lastOpenParen]).trimmingCharacters(in: .whitespaces)
            let optsStart = line.index(after: lastOpenParen)
            let optsEnd = line.index(before: line.endIndex)
            let rawOpts = String(line[optsStart..<optsEnd])
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            guard let fsType = rawOpts.first else { continue }
            entries.append(
                MountTableEntry(
                    deviceSource: source,
                    mountPoint: mountPoint,
                    filesystemType: fsType.lowercased(),
                    options: Array(rawOpts.dropFirst())
                )
            )
        }

        return entries
    }

    /// Parses `ps -axo pid=,args=` output to discover active `ntfs-3g` processes managing disks.
    public static func parseManagedNTFSProcesses(_ psOutput: String) -> [ManagedNTFSProcess] {
        var processes: [ManagedNTFSProcess] = []

        for rawLine in psOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.contains("ntfs-3g"), line.contains("/dev/disk") else {
                continue
            }

            // Skip ntfs-3g.probe or grep lines
            if line.contains("ntfs-3g.probe") || line.contains("grep") {
                continue
            }

            // Extract leading PID
            guard let firstSpace = line.firstIndex(where: { $0.isWhitespace }),
                  let pid = Int32(line[..<firstSpace])
            else {
                continue
            }

            let commandLine = String(line[firstSpace...]).trimmingCharacters(in: .whitespaces)

            // Match `/dev/(disk\d+(?:s\d+)?)` followed by mount point (which may contain spaces!) before ` -o `
            guard let devRange = commandLine.range(of: #"/dev/disk[0-9]+(s[0-9]+)?"#, options: .regularExpression) else {
                continue
            }

            let devicePath = String(commandLine[devRange])
            let bsdName = devicePath.replacingOccurrences(of: "/dev/", with: "")

            let afterDev = String(commandLine[devRange.upperBound...]).trimmingCharacters(in: .whitespaces)

            let mountPoint: String
            let optionsStr: String
            if let optRange = afterDev.range(of: " -o ") {
                mountPoint = String(afterDev[..<optRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                optionsStr = String(afterDev[optRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else {
                mountPoint = afterDev
                optionsStr = ""
            }

            guard !mountPoint.isEmpty, mountPoint.hasPrefix("/") else { continue }

            let optTokens = optionsStr.split(separator: ",").map(String.init)
            let isReadOnly = optTokens.contains("ro")
            let volNameHint = optTokens
                .first(where: { $0.hasPrefix("volname=") })?
                .replacingOccurrences(of: "volname=", with: "")

            processes.append(
                ManagedNTFSProcess(
                    pid: pid,
                    bsdName: bsdName,
                    mountPoint: mountPoint,
                    isReadOnly: isReadOnly,
                    volumeNameHint: volNameHint
                )
            )
        }

        return processes
    }

    /// Parses `diskutil info -plist <bsdName>` and merges with mount table + managed `ntfs-3g` process table.
    public static func parseDiskInfoPlist(
        _ data: Data,
        mountEntries: [MountTableEntry],
        managedProcesses: [ManagedNTFSProcess],
        capacityLookup: (String) -> (total: Int64?, available: Int64?) = Self.lookupMountPointCapacity
    ) throws -> DiskVolume? {
        guard let dict = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            return nil
        }

        guard let bsdName = dict["DeviceIdentifier"] as? String, !bsdName.isEmpty else {
            return nil
        }

        let wholeDisk = (dict["ParentWholeDisk"] as? String) ?? bsdName
        let isInternal = (dict["Internal"] as? Bool) ?? false
        let isRemovable = (dict["RemovableMediaOrExternalDevice"] as? Bool)
            ?? (dict["RemovableMedia"] as? Bool)
            ?? !isInternal
        let isExternal = !isInternal || isRemovable

        let rawContent = (dict["Content"] as? String) ?? ""
        let rawFsType = (dict["FilesystemType"] as? String) ?? ""
        let rawFsName = (dict["FilesystemName"] as? String) ?? ""

        let managedProc = managedProcesses.first(where: { $0.bsdName == bsdName })

        // Determine effective filesystem type even when unmounted or held by ntfs-3g
        let effectiveFsType: String
        if !rawFsType.isEmpty {
            effectiveFsType = rawFsType.lowercased()
        } else if managedProc != nil {
            effectiveFsType = "ntfs"
        } else if rawContent.lowercased().contains("ntfs") || rawFsName.lowercased().contains("ntfs") {
            effectiveFsType = "ntfs"
        } else {
            effectiveFsType = rawContent.lowercased()
        }

        let isNTFS = effectiveFsType.contains("ntfs")

        // Skip internal non-NTFS volumes (never touch macOS system partitions)
        if isInternal && !isNTFS && managedProc == nil {
            return nil
        }

        // Skip empty/non-filesystem partitions unless managed
        if effectiveFsType.isEmpty && managedProc == nil {
            return nil
        }

        let nativeMountPoint = (dict["MountPoint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let writableNative = (dict["WritableVolume"] as? Bool) ?? false

        var finalMountPoint: String?
        var mountMode: VolumeMountMode
        var managedPID: Int32?

        if let proc = managedProc,
           mountEntries.contains(where: { $0.mountPoint == proc.mountPoint })
        {
            finalMountPoint = proc.mountPoint
            mountMode = proc.isReadOnly ? .readOnlyManaged : .readWriteManaged
            managedPID = proc.pid
        } else if let mp = nativeMountPoint {
            finalMountPoint = mp
            let mountEntry = mountEntries.first(where: { $0.mountPoint == mp })
            let isRoFromMount = mountEntry?.isReadOnly ?? !writableNative
            if isNTFS && isRoFromMount {
                mountMode = .readOnlyNative
            } else if !isRoFromMount && writableNative {
                mountMode = .readWriteOther
            } else {
                mountMode = .readOnlyNative
            }
        } else {
            finalMountPoint = nil
            mountMode = .unmounted
        }

        let rawVolName = (dict["VolumeName"] as? String) ?? ""
        let resolvedName: String
        if !rawVolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedName = rawVolName
        } else if let hint = managedProc?.volumeNameHint, !hint.isEmpty {
            resolvedName = hint
        } else if let mp = finalMountPoint {
            resolvedName = URL(fileURLWithPath: mp).lastPathComponent
        } else {
            resolvedName = "未命名磁盘 (\(bsdName))"
        }

        var totalBytes = (dict["TotalSize"] as? NSNumber)?.int64Value
            ?? (dict["Size"] as? NSNumber)?.int64Value
            ?? 0

        var availableBytes: Int64? = (dict["VolumeFreeSpace"] as? NSNumber)?.int64Value
            ?? (dict["APFSContainerFree"] as? NSNumber)?.int64Value
            ?? (dict["FreeSpace"] as? NSNumber)?.int64Value

        // For FUSE-T/NFS mounts, diskutil doesn't know free space; query VFS mount point directly
        if let mp = finalMountPoint {
            let cap = capacityLookup(mp)
            if let mpTotal = cap.total, mpTotal > 0 {
                if totalBytes <= 0 { totalBytes = mpTotal }
            }
            if let mpAvail = cap.available {
                availableBytes = mpAvail
            }
        }

        let fsDisplayName: String
        if isNTFS {
            fsDisplayName = "NTFS"
        } else if !rawFsName.isEmpty {
            fsDisplayName = rawFsName
        } else {
            fsDisplayName = effectiveFsType.uppercased()
        }

        return DiskVolume(
            bsdName: bsdName,
            wholeDiskBsdName: wholeDisk,
            volumeName: resolvedName,
            volumeUUID: dict["VolumeUUID"] as? String,
            filesystemType: effectiveFsType,
            filesystemUserVisibleName: fsDisplayName,
            isExternal: isExternal,
            isRemovable: isRemovable,
            isInternal: isInternal,
            mountPoint: finalMountPoint,
            mountMode: mountMode,
            managedPID: managedPID,
            totalBytes: totalBytes,
            availableBytes: availableBytes,
            health: .unknown,
            mediaName: dict["MediaName"] as? String,
            busProtocol: dict["BusProtocol"] as? String
        )
    }

    public static func lookupMountPointCapacity(at mountPoint: String) -> (total: Int64?, available: Int64?) {
        let url = URL(fileURLWithPath: mountPoint)
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) else {
            return (nil, nil)
        }
        let total = values.volumeTotalCapacity.map { Int64($0) }
        let available = values.volumeAvailableCapacity.map { Int64($0) }
        return (total, available)
    }
}
