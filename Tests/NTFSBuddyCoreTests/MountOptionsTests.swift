import Foundation
import Testing
@testable import NTFSBuddyCore

@Suite("MountOptions and Security Validation")
struct MountOptionsTests {
    @Test("Builds safe FSKit native mount options without loopback NFS flags")
    func fskitMountOptions() {
        let fskitOpts = MountOptions(backend: .fskit).buildNtfs3gOptions(
            volumeName: "资料盘,测试/1",
            uid: 501,
            gid: 20
        )

        #expect(fskitOpts.contains("uid=501"))
        #expect(fskitOpts.contains("gid=20"))
        #expect(fskitOpts.contains("backend=fskit"))
        #expect(!fskitOpts.contains("location="))
        #expect(!fskitOpts.contains("rwsize="))
        #expect(fskitOpts.contains("nfc"))
        #expect(fskitOpts.contains("streams_interface=openxattr"))
        #expect(fskitOpts.contains("noappledouble"))
        #expect(fskitOpts.contains("namedattr"))
        #expect(fskitOpts.contains("windows_names"))
        #expect(fskitOpts.contains("noatime"))
        #expect(fskitOpts.contains("volname=资料盘 测试 1"))
        #expect(!fskitOpts.contains(",ro"))
    }

    @Test("Builds NFS loopback mount options with 1MiB rwsize and 127.0.0.1 location")
    func nfsMountOptions() {
        let opts = MountOptions(backend: .nfs).buildNtfs3gOptions(
            volumeName: "Elements",
            uid: 501,
            gid: 20
        )
        #expect(opts.contains("location=127.0.0.1"))
        #expect(opts.contains("backend=nfs"))
        #expect(opts.contains("rwsize=1048576"))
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
