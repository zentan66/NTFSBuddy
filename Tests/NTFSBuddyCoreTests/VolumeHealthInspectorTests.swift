import Testing
@testable import NTFSBuddyCore

@Suite("VolumeHealthInspector")
struct VolumeHealthInspectorTests {
    @Test("Maps ntfs-3g.probe exit codes accurately")
    func exitCodeMapping() {
        #expect(VolumeHealthInspector.interpretProbeResult(exitCode: 0, stderr: "") == .clean)
        #expect(VolumeHealthInspector.interpretProbeResult(exitCode: 14, stderr: "") == .hibernated)
        #expect(VolumeHealthInspector.interpretProbeResult(exitCode: 15, stderr: "") == .dirty)
        #expect(VolumeHealthInspector.interpretProbeResult(exitCode: 13, stderr: "") == .corrupt)
        #expect(VolumeHealthInspector.interpretProbeResult(exitCode: 19, stderr: "") == .permissionDenied)
    }

    @Test("Detects hibernation and dirty keywords from stderr fallback")
    func stderrFallback() {
        #expect(
            VolumeHealthInspector.interpretProbeResult(
                exitCode: 1,
                stderr: "Windows is hibernated, refused to mount."
            ) == .hibernated
        )
        #expect(
            VolumeHealthInspector.interpretProbeResult(
                exitCode: 1,
                stderr: "The disk contains an unclean file system (0, 0). Run chkdsk."
            ) == .dirty
        )
    }

    @Test("Produces descriptive BuddyError for unhealthy volumes")
    func errorMapping() {
        let hibErr = VolumeHealthInspector.errorForUnhealthyVolume(.hibernated, volumeName: "WinDisk")
        #expect(hibErr == .volumeHibernated(volumeName: "WinDisk"))
        #expect(hibErr?.recoverySuggestion != nil)

        let cleanErr = VolumeHealthInspector.errorForUnhealthyVolume(.clean, volumeName: "WinDisk")
        #expect(cleanErr == nil)
    }
}
