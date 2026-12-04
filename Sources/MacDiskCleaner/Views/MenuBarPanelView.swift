import AppKit
import SwiftUI

struct MenuBarPanelView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            diskStatusCard

            developerQuickSummary

            Divider()

            quickLinksSection

            Divider()

            startupSettingsSection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 345)
        .onAppear {
            viewModel.refreshVolumeStatus()
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.fill.badge.checkmark")
                .font(.title2)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 1) {
                Text("Mac Disk Cleaner")
                    .font(.headline)
                HStack(spacing: 5) {
                    if viewModel.isInstallingNcdu {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Installing ncdu automatically...")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Circle()
                            .fill(viewModel.ncduBinaryPath != nil ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(viewModel.ncduBinaryPath != nil ? "ncdu Engine Ready" : "Built-in APFS Engine")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if viewModel.ncduBinaryPath == nil {
                            Button("Install ncdu") {
                                Task {
                                    await viewModel.installNcduIfNeeded(silentFailure: false)
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.link)
                        }
                    }
                }
            }

            Spacer()

            Button {
                openDashboard(section: .quickClean)
            } label: {
                Label("Open Panel", systemImage: "macwindow")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var diskStatusCard: some View {
        let status = viewModel.volumeStatus
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Disk Status")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(status.healthLabel)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(status.healthColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(status.healthColor)
            }

            ProgressView(value: status.usedRatio)
                .tint(status.healthColor)

            HStack {
                Text("\(status.remainingPercent)% Left (\(ByteFormatting.compactGB(status.availableBytes)) Free)")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("\(ByteFormatting.compactGB(status.usedBytes)) / \(ByteFormatting.compactGB(status.totalBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var developerQuickSummary: some View {
        let topTargets = Array(
            viewModel.developerTargets
                .filter { $0.exists && $0.diskSize > 0 }
                .prefix(4)
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Developer Caches")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task {
                        await viewModel.refreshDeveloperTargets()
                    }
                } label: {
                    if viewModel.isScanningDeveloperTargets {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
                .help("Refresh Cache Sizes")
            }

            if topTargets.isEmpty {
                Text(viewModel.isScanningDeveloperTargets ? "Scanning caches..." : "No large developer caches found.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(topTargets) { item in
                    Button {
                        openDashboardAndScan(path: item.path)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(item.assessment.level.tintColor)
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text(ByteFormatting.string(item.diskSize))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if viewModel.safeReclaimableDeveloperBytes > 0 {
                Button {
                    viewModel.selectAllSafeDeveloperTargets()
                    Task {
                        await viewModel.cleanSelectedDeveloperTargets(mode: .trash)
                    }
                } label: {
                    Label(
                        "Move Safe Caches to Trash (\(ByteFormatting.string(viewModel.safeReclaimableDeveloperBytes)))",
                        systemImage: "trash.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
                .disabled(viewModel.isScanningDeveloperTargets)
            }
        }
    }

    private var quickLinksSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Quick Shortcuts")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)

            MenuBarLinkButton(title: "Open Desktop App", icon: "rectangle.and.hand.point.up.left.filled") {
                openDashboard(section: .quickClean)
            }
            MenuBarLinkButton(
                title: "Auto Clean Rules (\(viewModel.activeAutoCleanRuleCount) active)",
                icon: "calendar.badge.clock"
            ) {
                openDashboard(section: .autoClean)
            }
            MenuBarLinkButton(title: "Scan ~/Library with ncdu", icon: "books.vertical.fill") {
                openDashboardAndScan(path: "\(NSHomeDirectory())/Library")
            }
            MenuBarLinkButton(title: "Scan ~/Downloads with ncdu", icon: "arrow.down.circle.fill") {
                openDashboardAndScan(path: "\(NSHomeDirectory())/Downloads")
            }
            MenuBarLinkButton(title: "Choose Folder and Scan...", icon: "folder.badge.plus") {
                openDashboard(section: .explorer)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    viewModel.chooseAndScanDirectory()
                }
            }
            MenuBarLinkButton(title: "Open macOS Trash", icon: "trash") {
                DiskCleanupService.openTrashFolder()
            }
        }
    }

    private var startupSettingsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { viewModel.launchAtLoginEnabled },
                    set: { viewModel.setLaunchAtLogin($0) }
                )
            ) {
                Label("Launch at Login", systemImage: "power.circle.fill")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            MenuBarLinkButton(title: "Test Disk Alert Notification", icon: "bell.badge.fill") {
                viewModel.sendTestDiskNotification()
            }
        }
    }

    private var footerSection: some View {
        HStack {
            if viewModel.totalSessionFreedBytes > 0 {
                Text("Freed: +\(ByteFormatting.string(viewModel.totalSessionFreedBytes))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Text("Running in the menu bar")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.red)
        }
    }

    private func openDashboard(section: SidebarSection) {
        viewModel.selectedSection = section
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main-window")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openDashboardAndScan(path: String) {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main-window")
        NSApp.activate(ignoringOtherApps: true)
        viewModel.startExplorerScan(path: path)
    }
}

private struct MenuBarLinkButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isHovered ? Color.secondary.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
