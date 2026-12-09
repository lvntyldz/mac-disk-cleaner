import AppKit
import SwiftUI

struct MenuBarPanelView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var updater = UpdateService.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mac Disk Cleaner")
                .font(.headline)

            DiskStatusCard(status: viewModel.volumeStatus)

            cleanupSection

            Divider()

            VStack(spacing: 2) {
                MenuBarRow(title: "Open Mac Disk Cleaner", icon: "macwindow") {
                    openDashboard(section: .quickClean)
                }
                MenuBarRow(
                    title: "Schedules",
                    detail: viewModel.activeAutoCleanRuleCount > 0 ? "\(viewModel.activeAutoCleanRuleCount) on" : nil,
                    icon: "calendar.badge.clock"
                ) {
                    openDashboard(section: .autoClean)
                }
                updateRow
                MenuBarRow(title: "GitHub Page", icon: "link") {
                    NSWorkspace.shared.open(UpdateService.repositoryPage)
                }
            }

            Divider()

            HStack {
                Toggle(
                    "Open at Login",
                    isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)

                Spacer()

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            viewModel.refreshVolumeStatus()
        }
    }

    @ViewBuilder
    private var cleanupSection: some View {
        let safeBytes = viewModel.safeReclaimableDeveloperBytes

        if viewModel.isScanningDeveloperTargets && safeBytes == 0 {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking caches…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if safeBytes > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(ByteFormatting.string(safeBytes)) of caches can be removed safely.")
                    .font(.callout)
                Button {
                    viewModel.selectAllSafeDeveloperTargets()
                    Task { await viewModel.cleanSelectedDeveloperTargets(mode: .trash) }
                } label: {
                    Text("Clean Up Now")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isScanningDeveloperTargets)
            }
        } else {
            Label("No caches to clean right now.", systemImage: "checkmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func openDashboard(section: SidebarSection) {
        viewModel.selectedSection = section
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main-window")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private extension MenuBarPanelView {
    @ViewBuilder
    var updateRow: some View {
        switch updater.state {
        case .readyToInstall(let version):
            MenuBarRow(title: "Restart to Update", detail: "v\(version)", icon: "arrow.down.circle.fill") {
                updater.installAndRestart()
            }
        case .downloading(let version):
            MenuBarRow(title: "Downloading Update…", detail: "v\(version)", icon: "arrow.down.circle") {}
                .disabled(true)
        case .availableToDownload(let version):
            MenuBarRow(title: "Update Available", detail: "v\(version)", icon: "arrow.down.circle.fill") {
                NSWorkspace.shared.open(UpdateService.releasesPage)
            }
            .help(updater.cannotUpdateReason ?? "")
        case .checking:
            MenuBarRow(title: "Checking for Updates…", icon: "arrow.triangle.2.circlepath") {}
                .disabled(true)
        default:
            MenuBarRow(title: "Check for Updates", detail: "v\(updater.currentVersion)", icon: "arrow.triangle.2.circlepath") {
                Task { await updater.checkForUpdates() }
            }
        }
    }
}

private struct MenuBarRow: View {
    let title: String
    var detail: String? = nil
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                Text(title)
                Spacer()
                if let detail {
                    Text(detail)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isHovered ? Color.secondary.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
