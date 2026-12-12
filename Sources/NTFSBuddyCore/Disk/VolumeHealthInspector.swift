import Foundation

public struct VolumeHealthInspector: Sendable {
    public init() {}

    /// Maps `ntfs-3g.probe --readwrite` exit codes (from ntfs-3g `volume.h`) to `VolumeHealth`.
    /// - 0: NTFS_VOLUME_OK
    /// - 13: NTFS_VOLUME_CORRUPT
    /// - 14: NTFS_VOLUME_HIBERNATED
    /// - 15: NTFS_VOLUME_UNCLEAN_UNMOUNT
    /// - 16: NTFS_VOLUME_LOCKED
    /// - 19: NTFS_VOLUME_NO_PRIVILEGE
    public static func interpretProbeResult(exitCode: Int32, stderr: String) -> VolumeHealth {
        let lower = stderr.lowercased()

        switch exitCode {
        case 0:
            return .clean
        case 14:
            return .hibernated
        case 15:
            return .dirty
        case 13:
            return .corrupt
        case 19:
            return .permissionDenied
        default:
            if lower.contains("hibernat") || lower.contains("fast restart") || lower.contains("fast startup") {
                return .hibernated
            }
            if lower.contains("unclean") || lower.contains("dirty") || lower.contains("journal") || lower.contains("chkdsk") {
                return .dirty
            }
            if lower.contains("corrupt") || lower.contains("mft") {
                return .corrupt
            }
            if lower.contains("permission denied") || lower.contains("operation not permitted") {
                return .permissionDenied
            }
            return .unknown
        }
    }

    /// Converts an unhealthy probe outcome into a structured user-facing error.
    public static func errorForUnhealthyVolume(_ health: VolumeHealth, volumeName: String) -> BuddyError? {
        switch health {
        case .hibernated:
            return .volumeHibernated(volumeName: volumeName)
        case .dirty:
            return .volumeDirty(volumeName: volumeName)
        case .corrupt:
            return .volumeCorrupt(volumeName: volumeName)
        case .clean, .unknown, .permissionDenied:
            return nil
        }
    }
}
