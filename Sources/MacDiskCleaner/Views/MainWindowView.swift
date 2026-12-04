import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 235, ideal: 255, max: 290)
        } detail: {
            Group {
                switch viewModel.selectedSection {
                case .quickClean:
                    QuickCleanView(viewModel: viewModel)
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
        .frame(minWidth: 980, minHeight: 640)
        .alert(viewModel.alertTitle, isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
    }

    private var sidebarContent: some View {
        List(selection: $viewModel.selectedSection) {
            Section {
                diskSummaryCard
                    .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 8, trailing: 4))
                    .listRowBackground(Color.clear)
            }

            Section("Modules") {
                ForEach(SidebarSection.allCases) { section in
                    Label(section.title, systemImage: section.icon)
                        .tag(section)
                }
            }

            Section("Quick ncdu Scan") {
                QuickFolderScanButton(title: "Home Folder (~)", icon: "house.fill") {
                    viewModel.startExplorerScan(path: NSHomeDirectory())
                }
                QuickFolderScanButton(title: "~/Library", icon: "books.vertical.fill") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Library")
                }
                QuickFolderScanButton(title: "~/Library/Caches", icon: "internaldrive.fill") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Library/Caches")
                }
                QuickFolderScanButton(title: "~/Downloads", icon: "arrow.down.circle.fill") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Downloads")
                }
                QuickFolderScanButton(title: "~/development", icon: "chevron.left.forwardslash.chevron.right") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/development")
                }
                QuickFolderScanButton(title: "Choose Folder...", icon: "folder.badge.plus") {
                    viewModel.chooseAndScanDirectory()
                }
            }

            Section("Engine Status") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if viewModel.isInstallingNcdu {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Installing ncdu...")
                                .font(.caption.weight(.medium))
                        } else {
                            Circle()
                                .fill(viewModel.ncduBinaryPath != nil ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(viewModel.ncduBinaryPath != nil ? "ncdu Fast Engine Active" : "Built-in APFS Engine")
                                .font(.caption.weight(.medium))
                        }

                        Spacer()

                        if !viewModel.isInstallingNcdu && viewModel.ncduBinaryPath == nil {
                            Button("Install ncdu") {
                                Task {
                                    await viewModel.installNcduIfNeeded(silentFailure: false)
                                }
                            }
                            .controlSize(.mini)
                        }

                        Button {
                            DiskCleanupService.openTrashFolder()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .help("Open macOS Trash")
                    }

                    if viewModel.isInstallingNcdu && !viewModel.ncduInstallStatusText.isEmpty {
                        Text(viewModel.ncduInstallStatusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var diskSummaryCard: some View {
        let status = viewModel.volumeStatus
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Macintosh HD", systemImage: "internaldrive.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text(status.healthLabel)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(status.healthColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(status.healthColor)
            }

            ProgressView(value: status.usedRatio)
                .tint(status.healthColor)

            HStack {
                Text("\(ByteFormatting.compactGB(status.availableBytes)) Free")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(ByteFormatting.compactGB(status.usedBytes)) / \(ByteFormatting.compactGB(status.totalBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct QuickFolderScanButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct CleanupHistoryView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cleanup History")
                        .font(.title3.bold())
                    Text("Total space freed in this session: \(ByteFormatting.string(viewModel.totalSessionFreedBytes))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    DiskCleanupService.openTrashFolder()
                } label: {
                    Label("Open macOS Trash", systemImage: "trash")
                }
            }
            .padding(18)

            Divider()

            if viewModel.cleanupHistory.isEmpty {
                ContentUnavailableView(
                    "No Cleanup Yet",
                    systemImage: "sparkles",
                    description: Text("Folders you move to Trash or delete will be listed here.")
                )
            } else {
                List(viewModel.cleanupHistory) { item in
                    HStack(spacing: 12) {
                        Image(systemName: item.mode == .trash ? "trash.circle.fill" : "flame.circle.fill")
                            .font(.title2)
                            .foregroundStyle(item.mode == .trash ? .green : .red)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.headline)
                            Text(item.originalPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text("+\(ByteFormatting.string(item.freedBytes))")
                                .font(.subheadline.bold())
                                .foregroundStyle(.green)
                            Text(item.mode.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}
