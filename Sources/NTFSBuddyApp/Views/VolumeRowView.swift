import NTFSBuddyCore
import SwiftUI

struct VolumeRowView: View {
    let volume: DiskVolume
    let isBusy: Bool
    let onMountRW: () -> Void
    let onMountRO: () -> Void
    let onOpenFinder: () -> Void
    let onUnmount: () -> Void
    let onEject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                diskIcon

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(volume.volumeName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        statusPill
                    }

                    HStack(spacing: 5) {
                        Text(volume.filesystemUserVisibleName)
                        Text("·")
                        Text(volume.bsdName)
                        if let proto = volume.busProtocol, !proto.isEmpty {
                            Text("·")
                            Text(proto)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    actionButtons
                }
            }

            if volume.totalBytes > 0 {
                capacityBar
            }

            if !volume.health.allowsSafeWrite, let note = volume.health.warningDetail {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var diskIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(accentColor.opacity(0.14))
                .frame(width: 34, height: 34)

            Image(systemName: iconSymbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(accentColor)
        }
    }

    private var iconSymbol: String {
        if !volume.health.allowsSafeWrite {
            return "externaldrive.badge.exclamationmark"
        }
        if volume.mountMode == .readWriteManaged {
            return "externaldrive.fill.badge.checkmark"
        }
        if volume.isNTFS {
            return "externaldrive.fill"
        }
        return "externaldrive"
    }

    private var accentColor: Color {
        if !volume.health.allowsSafeWrite {
            return .orange
        }
        switch volume.mountMode {
        case .readWriteManaged:
            return .green
        case .readOnlyNative, .readOnlyManaged:
            return volume.isNTFS ? .orange : .secondary
        case .readWriteOther:
            return .blue
        case .unmounted:
            return .secondary
        }
    }

    private var borderColor: Color {
        if volume.mountMode == .readWriteManaged {
            return Color.green.opacity(0.35)
        }
        return Color.primary.opacity(0.08)
    }

    private var statusPill: some View {
        Text(pillTitle)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(accentColor.opacity(0.15), in: Capsule())
            .foregroundStyle(accentColor)
    }

    private var pillTitle: String {
        if !volume.health.allowsSafeWrite {
            return volume.health == .hibernated ? "休眠保护" : "脏盘保护"
        }
        switch volume.mountMode {
        case .readWriteManaged:
            return "可读写"
        case .readOnlyNative:
            return "只读"
        case .readOnlyManaged:
            return "只读保护"
        case .readWriteOther:
            return "可读写"
        case .unmounted:
            return "未挂载"
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 4) {
            if volume.isNTFS {
                if volume.mountMode == .readWriteManaged {
                    Button(action: onOpenFinder) {
                        Image(systemName: "folder.fill")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("在访达中打开")

                    Menu {
                        Button("在访达中打开", action: onOpenFinder)
                        Button("重新挂载读写（应用最新参数）", action: onMountRW)
                        Button("切回系统只读模式", action: onMountRO)
                        Button("卸载分区", action: onUnmount)
                        Divider()
                        Button("安全推出整块硬盘", role: .destructive, action: onEject)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 22, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Button(action: onMountRW) {
                        Text("开启读写")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentColor)
                    .controlSize(.small)
                    .help("以可读写模式重新挂载此 NTFS 磁盘")

                    if volume.mountPoint != nil {
                        Button(action: onOpenFinder) {
                            Image(systemName: "folder")
                                .frame(width: 22, height: 24)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("以只读方式在访达中打开")
                    }
                }
            } else if volume.mountPoint != nil {
                Button(action: onOpenFinder) {
                    Image(systemName: "folder")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在访达中打开")
            }

            Button(action: onEject) {
                Image(systemName: "eject.fill")
                    .font(.system(size: 11))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("安全刷盘并推出硬盘")
        }
    }

    private var capacityBar: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(0, geo.size.width * volume.usageFraction))
                }
            }
            .frame(height: 5)

            HStack {
                if let avail = volume.formattedAvailable {
                    Text("可用 \(avail)")
                } else {
                    Text(volume.mountMode.isMounted ? "已挂载" : "未挂载")
                }
                Spacer()
                Text("总计 \(volume.formattedTotal)")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    private var barColor: Color {
        if volume.usageFraction > 0.9 {
            return .red
        }
        if volume.mountMode == .readWriteManaged {
            return .green
        }
        return .accentColor.opacity(0.7)
    }
}
