import AppKit
import Foundation

/// High-level controller responsible for discovering external volumes, checking NTFS health,
/// mounting read-write via embedded FUSE-T + ntfs-3g, switching back to read-only, and safely ejecting.
public struct NTFSMountController: Sendable {
    private let runner: any CommandExecuting
    private let runtimeLocator: RuntimeLocator
    private let passwordlessManager: PasswordlessHelperManager

    public init(
        runner: any CommandExecuting = ShellRunner(),
        runtimeLocator: RuntimeLocator = RuntimeLocator(),
        passwordlessManager: PasswordlessHelperManager = PasswordlessHelperManager()
    ) {
        self.runner = runner
        self.runtimeLocator = runtimeLocator
        self.passwordlessManager = passwordlessManager
    }

    // MARK: - Discovery

    public func refreshVolumes() async -> [DiskVolume] {
        async let diskListOut = runner.run(
            executable: "/usr/sbin/diskutil",
            arguments: ["list", "-plist"],
            environment: nil
        )
        async let mountOut = runner.run(
            executable: "/sbin/mount",
            arguments: [],
            environment: nil
        )
        async let psOut = runner.run(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,args="],
            environment: nil
        )

        let listResult = await diskListOut
        let mountResult = await mountOut
        let psResult = await psOut

        guard listResult.isSuccess, let listData = listResult.stdout.data(using: .utf8) else {
            return []
        }

        let bsdNames = (try? DiskInfoParser.parseDiskListPlist(listData)) ?? []
        let mountEntries = DiskInfoParser.parseMountTable(mountResult.stdout)
        let managedProcs = DiskInfoParser.parseManagedNTFSProcesses(psResult.stdout)

        // Fetch `diskutil info -plist` concurrently for every candidate partition
        let volumes = await withTaskGroup(of: DiskVolume?.self) { group in
            for bsd in bsdNames {
                group.addTask {
                    let infoRes = await runner.run(
                        executable: "/usr/sbin/diskutil",
                        arguments: ["info", "-plist", bsd],
                        environment: nil
                    )
                    guard infoRes.isSuccess, let data = infoRes.stdout.data(using: .utf8) else {
                        return nil
                    }
                    return try? DiskInfoParser.parseDiskInfoPlist(
                        data,
                        mountEntries: mountEntries,
                        managedProcesses: managedProcs
                    )
                }
            }

            var collected: [DiskVolume] = []
            for await maybeVolume in group {
                if let volume = maybeVolume {
                    collected.append(volume)
                }
            }
            return collected
        }

        return volumes.sorted { lhs, rhs in
            if lhs.isNTFS != rhs.isNTFS {
                return lhs.isNTFS
            }
            if lhs.mountMode.isWritable != rhs.mountMode.isWritable {
                return lhs.mountMode.isWritable
            }
            return lhs.volumeName.localizedStandardCompare(rhs.volumeName) == .orderedAscending
        }
    }

    // MARK: - Mount Read-Write

    /// Safely unmounts any existing mount, probes NTFS cleanliness (blocking Windows hibernation/dirty volumes
    /// unless `forceUnsafe` is explicitly requested), and mounts read-write via bundled FUSE-T + ntfs-3g.
    public func mountReadWrite(
        volume: DiskVolume,
        options: MountOptions,
        forceUnsafe: Bool = false
    ) async throws -> String {
        guard MountOptions.isValidBSDName(volume.bsdName) else {
            throw BuddyError.invalidBSDName(volume.bsdName)
        }

        let runtime = try runtimeLocator.locateOrThrow()

        if options.backend == .fskit {
            let fskitStatus = EnvironmentChecker.checkFSKitExtensionStatus()
            if fskitStatus != .ready {
                throw BuddyError.fskitExtensionNotReady(fskitStatus)
            }
        }

        // Determine mount point under /Volumes/
        let mountOut = await runner.run(executable: "/sbin/mount", arguments: [], environment: nil)
        let currentMountPoints = Set(
            DiskInfoParser.parseMountTable(mountOut.stdout)
                .map(\.mountPoint)
                .filter { $0 != volume.mountPoint }
        )

        let targetMountPoint: String
        if let existing = volume.mountPoint, existing.hasPrefix("/Volumes/") {
            targetMountPoint = existing
        } else {
            targetMountPoint = MountOptions.resolveAvailableMountPoint(
                volumeName: volume.volumeName,
                fallbackBSDName: volume.bsdName,
                existingMountPoints: currentMountPoints
            )
        }

        let optString = options.buildNtfs3gOptions(
            volumeName: volume.volumeName,
            uid: getuid(),
            gid: getgid(),
            forceReadOnly: false
        )

        let args = [
            "mount-rw",
            runtime.runtimeRoot.path,
            volume.bsdName,
            targetMountPoint,
            optString,
            forceUnsafe ? "1" : "0",
            volume.mountPoint ?? ""
        ]

        let result = try await runHelper(
            arguments: args,
            runtime: runtime,
            prompt: "NTFSBuddy 需要管理员权限以将「\(volume.volumeName)」挂载为可读写模式。"
        )

        if !result.isSuccess {
            let health = VolumeHealthInspector.interpretProbeResult(
                exitCode: result.exitCode,
                stderr: result.combinedOutput
            )
            if let healthErr = VolumeHealthInspector.errorForUnhealthyVolume(health, volumeName: volume.volumeName) {
                throw healthErr
            }
            if result.exitCode == 4 {
                throw BuddyError.unmountFailed(bsdName: volume.bsdName, reason: result.combinedOutput)
            }
            throw BuddyError.mountFailed(volumeName: volume.volumeName, reason: result.combinedOutput)
        }

        return targetMountPoint
    }

    // MARK: - Switch to Read-Only

    public func mountReadOnly(volume: DiskVolume) async throws {
        guard MountOptions.isValidBSDName(volume.bsdName) else {
            throw BuddyError.invalidBSDName(volume.bsdName)
        }
        let runtime = try runtimeLocator.locateOrThrow()
        let result = try await runHelper(
            arguments: ["mount-ro", volume.bsdName, volume.mountPoint ?? ""],
            runtime: runtime,
            prompt: "NTFSBuddy 需要管理员权限以将「\(volume.volumeName)」切换回系统只读模式。"
        )
        if !result.isSuccess {
            throw BuddyError.mountFailed(volumeName: volume.volumeName, reason: result.combinedOutput)
        }
    }

    // MARK: - Unmount & Safe Eject

    public func unmount(volume: DiskVolume) async throws {
        guard MountOptions.isValidBSDName(volume.bsdName) else {
            throw BuddyError.invalidBSDName(volume.bsdName)
        }

        // Non-managed native mounts can be unmounted directly without elevation
        if volume.mountMode == .readOnlyNative || volume.mountMode == .readWriteOther {
            let res = await runner.run(
                executable: "/usr/sbin/diskutil",
                arguments: ["unmount", volume.devicePath],
                environment: nil
            )
            if res.isSuccess { return }
        }

        let runtime = try runtimeLocator.locateOrThrow()
        let result = try await runHelper(
            arguments: ["unmount", volume.bsdName, volume.mountPoint ?? ""],
            runtime: runtime,
            prompt: "NTFSBuddy 需要管理员权限以卸载「\(volume.volumeName)」。"
        )
        if !result.isSuccess {
            throw BuddyError.unmountFailed(bsdName: volume.bsdName, reason: result.combinedOutput)
        }
    }

    public func safeEject(volume: DiskVolume) async throws {
        guard MountOptions.isValidBSDName(volume.bsdName),
              MountOptions.isValidBSDName(volume.wholeDiskBsdName)
        else {
            throw BuddyError.invalidBSDName(volume.bsdName)
        }

        // If this isn't a FUSE-T managed volume, try unprivileged `diskutil eject` first
        if volume.managedPID == nil && volume.mountMode != .readWriteManaged && volume.mountMode != .readOnlyManaged {
            let res = await runner.run(
                executable: "/usr/sbin/diskutil",
                arguments: ["eject", volume.wholeDiskDevicePath],
                environment: nil
            )
            if res.isSuccess { return }
        }

        let runtime = try runtimeLocator.locateOrThrow()
        let result = try await runHelper(
            arguments: ["eject", volume.bsdName, volume.wholeDiskBsdName, volume.mountPoint ?? ""],
            runtime: runtime,
            prompt: "NTFSBuddy 需要管理员权限以安全刷盘并推出「\(volume.volumeName)」。"
        )
        if !result.isSuccess {
            throw BuddyError.ejectFailed(volumeName: volume.volumeName, reason: result.combinedOutput)
        }
    }

    // MARK: - Finder Helper

    @MainActor
    public func openInFinder(mountPoint: String) {
        let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
        NSWorkspace.shared.open(url)
    }

    // MARK: - Private Privilege Dispatch

    private func runHelper(
        arguments: [String],
        runtime: RuntimePaths,
        prompt: String
    ) async throws -> CommandOutput {
        // Prefer passwordless root helper when user explicitly configured it and hashes match
        if passwordlessManager.status() == .installedUpToDate {
            let sudoRes = await runner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", PasswordlessHelperManager.installedHelperPath] + arguments,
                environment: nil
            )
            // If sudo -n succeeds or fails with helper exit code (not sudo auth error), return directly
            if sudoRes.exitCode != 1 || !sudoRes.stderr.lowercased().contains("password is required") {
                return sudoRes
            }
        }

        let shellCmd = ShellRunner.buildShellCommand(
            executable: runtime.helperScript.path,
            arguments: arguments
        )
        return try await runner.runAsAdministrator(
            shellCommand: shellCmd,
            prompt: prompt
        )
    }
}
