import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var autoMountNTFSReadWrite: Bool
    public var showNonNTFSExternalDisks: Bool
    public var openFinderAfterMount: Bool
    public var notifyOnDiskEvents: Bool
    public var unmountManagedDisksOnQuit: Bool
    public var mountOptions: MountOptions

    public static let `default` = AppSettings(
        autoMountNTFSReadWrite: false,
        showNonNTFSExternalDisks: true,
        openFinderAfterMount: true,
        notifyOnDiskEvents: true,
        unmountManagedDisksOnQuit: false,
        mountOptions: .default
    )

    public init(
        autoMountNTFSReadWrite: Bool = false,
        showNonNTFSExternalDisks: Bool = true,
        openFinderAfterMount: Bool = true,
        notifyOnDiskEvents: Bool = true,
        unmountManagedDisksOnQuit: Bool = false,
        mountOptions: MountOptions = .default
    ) {
        self.autoMountNTFSReadWrite = autoMountNTFSReadWrite
        self.showNonNTFSExternalDisks = showNonNTFSExternalDisks
        self.openFinderAfterMount = openFinderAfterMount
        self.notifyOnDiskEvents = notifyOnDiskEvents
        self.unmountManagedDisksOnQuit = unmountManagedDisksOnQuit
        self.mountOptions = mountOptions
    }
}

public final class AppSettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "local.niko.NTFSBuddy.settings.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return .default
        }
        return decoded
    }

    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}
