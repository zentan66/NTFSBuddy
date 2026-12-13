import Foundation

public struct RuntimePaths: Sendable, Equatable {
    public let runtimeRoot: URL
    public let ntfs3g: URL
    public let ntfs3gProbe: URL
    public let goNfsv4: URL
    public let libFuseT: URL
    public let helperScript: URL
    public let fskitApp: URL?
    public let ntfsInfo: URL?
    public let ntfsLabel: URL?

    public init(
        runtimeRoot: URL,
        ntfs3g: URL,
        ntfs3gProbe: URL,
        goNfsv4: URL,
        libFuseT: URL,
        helperScript: URL,
        fskitApp: URL? = nil,
        ntfsInfo: URL? = nil,
        ntfsLabel: URL? = nil
    ) {
        self.runtimeRoot = runtimeRoot
        self.ntfs3g = ntfs3g
        self.ntfs3gProbe = ntfs3gProbe
        self.goNfsv4 = goNfsv4
        self.libFuseT = libFuseT
        self.helperScript = helperScript
        self.fskitApp = fskitApp
        self.ntfsInfo = ntfsInfo
        self.ntfsLabel = ntfsLabel
    }

    public var missingComponents: [String] {
        let fm = FileManager.default
        var missing: [String] = []
        if !fm.isExecutableFile(atPath: ntfs3g.path) { missing.append("ntfs-3g") }
        if !fm.isExecutableFile(atPath: ntfs3gProbe.path) { missing.append("ntfs-3g.probe") }
        if !fm.isExecutableFile(atPath: goNfsv4.path) { missing.append("go-nfsv4 (FUSE-T)") }
        if !fm.fileExists(atPath: libFuseT.path) { missing.append("libfuse-t.dylib") }
        if !fm.isExecutableFile(atPath: helperScript.path) { missing.append("ntfsbuddy-helper.sh") }
        return missing
    }

    public var isComplete: Bool {
        missingComponents.isEmpty
    }
}

public struct RuntimeLocator: Sendable {
    private let candidateRoots: [URL]

    public init(candidateRoots: [URL]? = nil) {
        if let candidateRoots {
            self.candidateRoots = candidateRoots
        } else {
            self.candidateRoots = Self.defaultCandidateRoots()
        }
    }

    public func locate() -> RuntimePaths? {
        for root in candidateRoots {
            let paths = Self.buildPaths(at: root)
            if paths.isComplete {
                return paths
            }
        }
        if let first = candidateRoots.first {
            return Self.buildPaths(at: first)
        }
        return nil
    }

    public func locateOrThrow() throws -> RuntimePaths {
        guard let paths = locate() else {
            throw BuddyError.missingRuntime("runtime 目录")
        }
        let missing = paths.missingComponents
        if !missing.isEmpty {
            throw BuddyError.missingRuntime(missing.joined(separator: ", "))
        }
        return paths
    }

    public static func buildPaths(at root: URL) -> RuntimePaths {
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let frameworks = root.appendingPathComponent("Frameworks", isDirectory: true)
        let fm = FileManager.default

        let ntfsInfo = bin.appendingPathComponent("ntfsinfo")
        let ntfsLabel = bin.appendingPathComponent("ntfslabel")
        let fskitApp = root.appendingPathComponent("fuse-t.app", isDirectory: true)

        return RuntimePaths(
            runtimeRoot: root,
            ntfs3g: bin.appendingPathComponent("ntfs-3g"),
            ntfs3gProbe: bin.appendingPathComponent("ntfs-3g.probe"),
            goNfsv4: bin.appendingPathComponent("go-nfsv4"),
            libFuseT: frameworks.appendingPathComponent("libfuse-t.dylib"),
            helperScript: bin.appendingPathComponent("ntfsbuddy-helper.sh"),
            fskitApp: fm.fileExists(atPath: fskitApp.path) ? fskitApp : nil,
            ntfsInfo: fm.isExecutableFile(atPath: ntfsInfo.path) ? ntfsInfo : nil,
            ntfsLabel: fm.isExecutableFile(atPath: ntfsLabel.path) ? ntfsLabel : nil
        )
    }

    public static func defaultCandidateRoots() -> [URL] {
        var roots: [URL] = []

        // 1. Inside packaged NTFSBuddy.app/Contents/Resources/runtime
        if let resURL = Bundle.main.resourceURL {
            roots.append(resURL.appendingPathComponent("runtime", isDirectory: true))
        }

        // 2. Relative to executable (../Resources/runtime)
        if let execURL = Bundle.main.executableURL {
            let contentsURL = execURL.deletingLastPathComponent().deletingLastPathComponent()
            roots.append(
                contentsURL
                    .appendingPathComponent("Resources", isDirectory: true)
                    .appendingPathComponent("runtime", isDirectory: true)
            )
        }

        // 3. Development build folder relative to current working directory
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        roots.append(cwd.appendingPathComponent(".build/runtime", isDirectory: true))

        // 4. Development build folder relative to source file location (SwiftPM dev & tests)
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Runtime
            .deletingLastPathComponent() // NTFSBuddyCore
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Project root
        roots.append(sourceURL.appendingPathComponent(".build/runtime", isDirectory: true))

        return roots
    }
}
