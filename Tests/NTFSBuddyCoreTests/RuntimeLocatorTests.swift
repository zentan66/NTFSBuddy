import Foundation
import Testing
@testable import NTFSBuddyCore

@Suite("RuntimeLocator and Embedded NTFS Tools")
struct RuntimeLocatorTests {
    @Test("Locates complete local runtime built inside project")
    func locateLocalRuntime() throws {
        let locator = RuntimeLocator()
        let paths = try locator.locateOrThrow()
        #expect(paths.isComplete)
        #expect(paths.missingComponents.isEmpty)
    }

    @Test("Reports missing components for an empty directory")
    func detectsMissingRuntime() {
        let fakeRoot = URL(fileURLWithPath: "/nonexistent/ntfsbuddy-runtime")
        let locator = RuntimeLocator(candidateRoots: [fakeRoot])
        let paths = locator.locate()
        #expect(paths != nil)
        #expect(paths?.isComplete == false)
        #expect(paths?.missingComponents.contains("ntfs-3g") == true)
    }

    @Test("End-to-end probe on a real synthetic NTFS image succeeds with clean exit code 0")
    func probeSyntheticNTFSImage() async throws {
        let locator = RuntimeLocator()
        let paths = try locator.locateOrThrow()
        let mkntfsURL = paths.runtimeRoot.appendingPathComponent("bin/mkntfs")
        guard FileManager.default.isExecutableFile(atPath: mkntfsURL.path) else {
            return
        }

        let imageURL = paths.runtimeRoot.appendingPathComponent("unit-test-\(UUID().uuidString).img")
        defer { try? FileManager.default.removeItem(at: imageURL) }

        // Create an 8MB sparse raw file strictly inside .build/runtime
        FileManager.default.createFile(atPath: imageURL.path, contents: nil)
        let fh = try FileHandle(forWritingTo: imageURL)
        try fh.truncate(atOffset: 8 * 1024 * 1024)
        try fh.close()

        let runner = ShellRunner()
        let fmt = await runner.run(
            executable: mkntfsURL.path,
            arguments: ["-F", "-Q", "-L", "BuddyUnitTest", imageURL.path]
        )
        #expect(fmt.isSuccess, "mkntfs failed: \(fmt.combinedOutput)")

        let probe = await runner.run(
            executable: paths.ntfs3gProbe.path,
            arguments: ["--readwrite", imageURL.path]
        )
        let health = VolumeHealthInspector.interpretProbeResult(exitCode: probe.exitCode, stderr: probe.stderr)
        #expect(probe.exitCode == 0)
        #expect(health == .clean)

        if let ntfsLabel = paths.ntfsLabel {
            let lbl = await runner.run(executable: ntfsLabel.path, arguments: [imageURL.path])
            #expect(lbl.isSuccess)
            #expect(lbl.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "BuddyUnitTest")
        }
    }
}
