import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 210, ideal: 225, max: 260)
        } detail: {
            Group {
                switch viewModel.selectedSection {
                case .quickClean:
                    QuickCleanView(viewModel: viewModel)
                case .buildArtifacts:
                    BuildArtifactsView(viewModel: viewModel)
                case .autoClean:
                    AutoCleanView(viewModel: viewModel)
                case .explorer:
                    ExplorerView(viewModel: viewModel)
                case .history:
                    CleanupHistoryView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 600)
        .alert(viewModel.alertTitle, isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selectedSection) {
                Section {
                    DiskStatusCard(status: viewModel.volumeStatus)
                        .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 10, trailing: 4))
                        .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(SidebarSection.allCases) { section in
                        Label(section.title, systemImage: section.icon)
                            .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)

            if viewModel.isInstallingNcdu {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Setting up faster scanning…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }
}

/// Shared disk usage card used in the sidebar and the menu bar panel.
struct DiskStatusCard: View {
    let status: VolumeStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(ByteFormatting.compactGB(status.availableBytes)) free")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text(status.healthLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status.healthColor)
            }

            ProgressView(value: status.usedRatio)
                .tint(status.healthColor)

            Text("of \(ByteFormatting.compactGB(status.totalBytes)) on \(status.volumeName)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Shared page header: a title, one plain sentence, and optional actions on the right.
struct PageHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.bold())
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            actions
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }
}

struct CleanupHistoryView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "History",
                subtitle: viewModel.totalSessionFreedBytes > 0
                    ? "You freed \(ByteFormatting.string(viewModel.totalSessionFreedBytes)) in total."
                    : "What you clean will show up here."
            ) {
                Button {
                    DiskCleanupService.openTrashFolder()
                } label: {
                    Label("Open Trash", systemImage: "trash")
                }
            }

            Divider()

            if viewModel.cleanupHistory.isEmpty {
                ContentUnavailableView(
                    "Nothing Cleaned Yet",
                    systemImage: "sparkles",
                    description: Text("Files you move to the Trash are listed here.")
                )
            } else {
                List(viewModel.cleanupHistory) { item in
                    HStack(spacing: 12) {
                        Image(systemName: item.mode == .trash ? "trash" : "xmark.bin")
                            .foregroundStyle(.secondary)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text(item.timestamp, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            + Text(item.mode == .trash ? " ago · in Trash" : " ago · deleted")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(ByteFormatting.string(item.freedBytes))
                            .font(.body.monospacedDigit().weight(.medium))
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}
