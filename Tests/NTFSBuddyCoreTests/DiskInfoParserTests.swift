import Foundation
import Testing
@testable import NTFSBuddyCore

@Suite("DiskInfoParser")
struct DiskInfoParserTests {
    @Test("Parses diskutil list plist and ignores EFI/system helper partitions")
    func parseDiskList() throws {
        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AllDisksAndPartitions</key>
            <array>
                <dict>
                    <key>DeviceIdentifier</key><string>disk4</string>
                    <key>Partitions</key>
                    <array>
                        <dict>
                            <key>Content</key><string>EFI</string>
                            <key>DeviceIdentifier</key><string>disk4s1</string>
                        </dict>
                        <dict>
                            <key>Content</key><string>Microsoft Basic Data</string>
                            <key>DeviceIdentifier</key><string>disk4s2</string>
                        </dict>
                    </array>
                </dict>
                <dict>
                    <key>DeviceIdentifier</key><string>disk5</string>
                    <key>Content</key><string>Windows_NTFS</string>
                </dict>
            </array>
        </dict>
        </plist>
        """
        let data = try #require(plistXML.data(using: .utf8))
        let disks = try DiskInfoParser.parseDiskListPlist(data)
        #expect(disks == ["disk4s2", "disk5"])
    }

    @Test("Parses mount table including spaces in mount points and FUSE-T NFS entries")
    func parseMountTable() {
        let sample = """
        /dev/disk3s1s1 on / (apfs, sealed, local, read-only, journaled)
        /dev/disk4s2 on /Volumes/WD Elements (ntfs, local, nodev, nosuid, read-only, noowners)
        127.0.0.1:/ on /Volumes/My Backup Drive (nfs, nodev, nosuid, mounted by niko)
        """
        let entries = DiskInfoParser.parseMountTable(sample)
        #expect(entries.count == 3)
        #expect(entries[1].deviceSource == "/dev/disk4s2")
        #expect(entries[1].mountPoint == "/Volumes/WD Elements")
        #expect(entries[1].filesystemType == "ntfs")
        #expect(entries[1].isReadOnly == true)

        #expect(entries[2].deviceSource == "127.0.0.1:/")
        #expect(entries[2].mountPoint == "/Volumes/My Backup Drive")
        #expect(entries[2].filesystemType == "nfs")
        #expect(entries[2].isReadOnly == false)
    }

    @Test("Parses running ntfs-3g processes including spaces in mount paths and skips probe")
    func parseManagedProcesses() {
        let sample = """
          101 /sbin/launchd
         4512 /Applications/NTFSBuddy.app/Contents/Resources/runtime/bin/ntfs-3g /dev/disk4s2 /Volumes/WD Elements -o uid=501,gid=20,volname=WD Elements,location=127.0.0.1,backend=nfs
         4520 /Applications/NTFSBuddy.app/Contents/Resources/runtime/bin/ntfs-3g.probe --readwrite /dev/disk4s2
         4800 /usr/local/bin/ntfs-3g /dev/disk5s1 /Volumes/Archive -o ro,volname=Archive
        """
        let procs = DiskInfoParser.parseManagedNTFSProcesses(sample)
        #expect(procs.count == 2)

        #expect(procs[0].pid == 4512)
        #expect(procs[0].bsdName == "disk4s2")
        #expect(procs[0].mountPoint == "/Volumes/WD Elements")
        #expect(procs[0].isReadOnly == false)
        #expect(procs[0].volumeNameHint == "WD Elements")

        #expect(procs[1].pid == 4800)
        #expect(procs[1].bsdName == "disk5s1")
        #expect(procs[1].mountPoint == "/Volumes/Archive")
        #expect(procs[1].isReadOnly == true)
    }

    @Test("Recognizes FUSE-T managed NTFS volume even when diskutil reports unmounted")
    func mergeManagedNTFSVolume() throws {
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>DeviceIdentifier</key><string>disk4s2</string>
            <key>ParentWholeDisk</key><string>disk4</string>
            <key>Content</key><string>Microsoft Basic Data</string>
            <key>VolumeName</key><string></string>
            <key>MountPoint</key><string></string>
            <key>Internal</key><false/>
            <key>RemovableMediaOrExternalDevice</key><true/>
            <key>TotalSize</key><integer>1000000000000</integer>
            <key>BusProtocol</key><string>USB</string>
        </dict>
        </plist>
        """
        let data = try #require(infoPlist.data(using: .utf8))
        let mounts = [
            MountTableEntry(
                deviceSource: "127.0.0.1:/",
                mountPoint: "/Volumes/WD Elements",
                filesystemType: "nfs",
                options: ["nodev", "nosuid"]
            )
        ]
        let procs = [
            ManagedNTFSProcess(
                pid: 4512,
                bsdName: "disk4s2",
                mountPoint: "/Volumes/WD Elements",
                isReadOnly: false,
                volumeNameHint: "WD Elements"
            )
        ]

        let volume = try DiskInfoParser.parseDiskInfoPlist(
            data,
            mountEntries: mounts,
            managedProcesses: procs,
            capacityLookup: { _ in (total: 1_000_000_000_000, available: 400_000_000_000) }
        )

        let unwrapped = try #require(volume)
        #expect(unwrapped.isNTFS == true)
        #expect(unwrapped.mountMode == .readWriteManaged)
        #expect(unwrapped.mountPoint == "/Volumes/WD Elements")
        #expect(unwrapped.volumeName == "WD Elements")
        #expect(unwrapped.managedPID == 4512)
        #expect(unwrapped.availableBytes == 400_000_000_000)
        #expect(unwrapped.usedBytes == 600_000_000_000)
    }

    @Test("Filters out internal macOS APFS system volumes")
    func filtersInternalAPFS() throws {
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>DeviceIdentifier</key><string>disk3s1</string>
            <key>ParentWholeDisk</key><string>disk3</string>
            <key>FilesystemType</key><string>apfs</string>
            <key>VolumeName</key><string>Macintosh HD</string>
            <key>MountPoint</key><string>/</string>
            <key>Internal</key><true/>
            <key>RemovableMediaOrExternalDevice</key><false/>
        </dict>
        </plist>
        """
        let data = try #require(infoPlist.data(using: .utf8))
        let volume = try DiskInfoParser.parseDiskInfoPlist(data, mountEntries: [], managedProcesses: [])
        #expect(volume == nil)
    }
}
