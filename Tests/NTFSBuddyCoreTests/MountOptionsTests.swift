import Foundation
import Testing
@testable import NTFSBuddyCore

@Suite("MountOptions and Security Validation")
struct MountOptionsTests {
    @Test("Builds safe default FUSE-T + ntfs-3g mount options")
    func defaultMountOptions() {
        let opts = MountOptions.default.buildNtfs3gOptions(
            volumeName: "资料盘,测试/1",
            uid: 501,
            gid: 20
        )

        #expect(opts.contains("uid=501"))
        #expect(opts.contains("gid=20"))
        #expect(opts.contains("location=127.0.0.1"))
        #expect(opts.contains("backend=nfs"))
        #expect(opts.contains("rwsize=1048576"))
        #expect(opts.contains("nfc"))
        #expect(opts.contains("streams_interface=openxattr"))
        #expect(opts.contains("noappledouble"))
        #expect(opts.contains("namedattr"))
        #expect(opts.contains("windows_names"))
        #expect(opts.contains("noatime"))
        #expect(opts.contains("volname=资料盘 测试 1"))
        #expect(!opts.contains(",ro"))
    }

    @Test("Validates BSD names strictly against injection")
    func bsdNameValidation() {
        #expect(MountOptions.isValidBSDName("disk4"))
        #expect(MountOptions.isValidBSDName("disk4s1"))
        #expect(MountOptions.isValidBSDName("disk12s3"))

        #expect(!MountOptions.isValidBSDName(""))
        #expect(!MountOptions.isValidBSDName("/dev/disk4s1"))
        #expect(!MountOptions.isValidBSDName("disk4s1; rm -rf /"))
        #expect(!MountOptions.isValidBSDName("disk4s1 && id"))
        #expect(!MountOptions.isValidBSDName("../disk4s1"))
    }

    @Test("Resolves mount point collisions cleanly under /Volumes")
    func resolveMountPointCollision() {
        let mp = MountOptions.resolveAvailableMountPoint(
            volumeName: "Elements",
            fallbackBSDName: "disk4s2",
            existingMountPoints: ["/Volumes/Elements", "/Volumes/Elements 1"],
            pathExists: { _ in false }
        )
        #expect(mp == "/Volumes/Elements 2")
    }

    @Test("Shell quoting safely escapes single quotes and spaces")
    func shellQuoting() {
        let quoted = ShellRunner.shellQuote("My 'NTFS' $Disk")
        #expect(quoted == "'My '\\''NTFS'\\'' $Disk'")
    }
}
