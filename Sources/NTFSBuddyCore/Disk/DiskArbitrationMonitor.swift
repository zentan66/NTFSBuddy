import DiskArbitration
import Foundation

public enum DiskArbitrationEvent: Sendable {
    case appeared(bsdName: String)
    case disappeared(bsdName: String)
    case changed(bsdName: String)
}

private func extractBSDName(from disk: DADisk) -> String? {
    guard let cString = DADiskGetBSDName(disk) else { return nil }
    return String(cString: cString)
}

private func diskAppearedCallback(disk: DADisk, context: UnsafeMutableRawPointer?) {
    guard let context, let bsd = extractBSDName(from: disk) else { return }
    let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.emit(.appeared(bsdName: bsd))
}

private func diskDisappearedCallback(disk: DADisk, context: UnsafeMutableRawPointer?) {
    guard let context, let bsd = extractBSDName(from: disk) else { return }
    let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.emit(.disappeared(bsdName: bsd))
}

private func diskChangedCallback(disk: DADisk, keys: CFArray, context: UnsafeMutableRawPointer?) {
    guard let context, let bsd = extractBSDName(from: disk) else { return }
    let monitor = Unmanaged<DiskArbitrationMonitor>.fromOpaque(context).takeUnretainedValue()
    monitor.emit(.changed(bsdName: bsd))
}

/// Monitors macOS DiskArbitration events in real time on a background serial queue.
public final class DiskArbitrationMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.niko.NTFSBuddy.diskArbitration", qos: .utility)
    private var session: DASession?
    private var isStarted = false
    private let onEvent: @Sendable (DiskArbitrationEvent) -> Void

    public init(onEvent: @escaping @Sendable (DiskArbitrationEvent) -> Void) {
        self.onEvent = onEvent
    }

    deinit {
        stop()
    }

    fileprivate func emit(_ event: DiskArbitrationEvent) {
        onEvent(event)
    }

    public func start() {
        queue.sync {
            guard !isStarted else { return }
            guard let newSession = DASessionCreate(kCFAllocatorDefault) else { return }
            session = newSession
            isStarted = true

            let context = Unmanaged.passUnretained(self).toOpaque()
            DARegisterDiskAppearedCallback(newSession, nil, diskAppearedCallback, context)
            DARegisterDiskDisappearedCallback(newSession, nil, diskDisappearedCallback, context)
            DARegisterDiskDescriptionChangedCallback(newSession, nil, nil, diskChangedCallback, context)
            DASessionSetDispatchQueue(newSession, queue)
        }
    }

    public func stop() {
        queue.sync {
            guard isStarted, let activeSession = session else { return }
            DASessionSetDispatchQueue(activeSession, nil)
            session = nil
            isStarted = false
        }
    }
}
