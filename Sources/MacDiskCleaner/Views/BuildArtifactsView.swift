import SwiftUI

struct BuildArtifactsView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isConfirmingPermanentDelete = false

    private struct ProjectGroup: Identifiable {
        let path: String
        let name: String
        let items: [BuildArtifact]

        var id: String { path }
        var totalBytes: Int64 { items.reduce(0) { $0 + $1.diskSize } }
    }

    private var projectGroups: [ProjectGroup] {
        Dictionary(grouping: viewModel.filteredBuildArtifacts, by: \.projectPath)
            .map { path, items in
                ProjectGroup(
                    path: path,
                    name: items.first?.projectName ?? URL(fileURLWithPath: path).lastPathComponent,
                    items: items.sorted { $0.diskSize > $1.diskSize }
                )
            }
            .sorted { $0.totalBytes > $1.totalBytes }
    }

    private func filterTitle(_ filter: BuildArtifactFilter) -> String {
        switch filter {
        case .all: return "All (\(viewModel.buildArtifacts.count))"
        case .verified: return "Verified (\(viewModel.verifiedBuildArtifactCount))"
        case .likely: return "Likely (\(viewModel.likelyBuildArtifactCount))"
        }
    }

    /// Shown when the filters match nothing while there are results overall.
    private var emptyFilterCaption: String {
        let verification = viewModel.buildArtifactFilter
        switch (verification, viewModel.buildEcosystemFilter) {
        case (.all, .some(let ecosystem)):
            return "No \(ecosystem.displayName) folders in this scan."
        case (_, nil):
            return "No \(verification.title.lowercased()) folders in this scan."
        case (_, .some(let ecosystem)):
            return "No \(verification.title.lowercased()) \(ecosystem.displayName) folders in this scan."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Build Cleaner",
                subtitle: "Find compiled build outputs (target, build, bin, dist…) left behind in your project folders."
            ) {
                if viewModel.buildScanRootPath != nil {
                    Button {
                        if let root = viewModel.buildScanRootPath {
                            viewModel.startBuildArtifactScan(path: root)
                        }
                    } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isScanningBuildArtifacts)
                }

                Button {
                    viewModel.chooseAndScanBuildArtifacts()
                } label: {
                    Label("Choose Folder…", systemImage: "folder.badge.magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isScanningBuildArtifacts)
            }

            if viewModel.buildScanRootPath == nil && !viewModel.isScanningBuildArtifacts {
                ContentUnavailableView(
                    "No Folder Selected",
                    systemImage: "folder.badge.magnifyingglass",
                    description: Text("Choose the folder that holds your projects. Build outputs are checked against project files (pom.xml, Cargo.toml, package.json…) and content signatures, so folders that merely share a name with a build output are ignored.")
                )
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        // LazyVStack keeps section switches fast: with hundreds of found
                        // folders, rendering every row eagerly makes returning to this
                        // section take a noticeable moment.
                        LazyVStack(alignment: .leading, spacing: 20) {
                            summaryCard

                            if viewModel.isScanningBuildArtifacts {
                                scanProgressBanner
                            }

                            if !viewModel.buildArtifacts.isEmpty {
                                filterToolbar
                            }

                            ForEach(projectGroups) { group in
                                projectSection(group)
                            }

                            if !viewModel.buildArtifacts.isEmpty && projectGroups.isEmpty {
                                Text(emptyFilterCaption)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 24)
                            }

                            if !viewModel.isScanningBuildArtifacts && viewModel.buildArtifacts.isEmpty {
                                ContentUnavailableView(
                                    "No Build Outputs Found",
                                    systemImage: "checkmark.seal",
                                    description: Text("There are no recognizable build output folders under \(viewModel.buildScanRootPath ?? "").")
                                )
                                .frame(maxWidth: .infinity, minHeight: 160)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                    }

                    // The badge meanings stay pinned to the bottom instead of
                    // scrolling away with the results.
                    if !viewModel.buildArtifacts.isEmpty {
                        Divider()
                        legendBar
                    }
                }
            }
        }
        .confirmationDialog(
            "Delete \(viewModel.selectedBuildArtifactIDs.count) \(viewModel.selectedBuildArtifactIDs.count == 1 ? "folder" : "folders") for good?",
            isPresented: $isConfirmingPermanentDelete,
            titleVisibility: .visible
        ) {
            Button("Delete \(ByteFormatting.string(viewModel.selectedBuildArtifactBytes))", role: .destructive) {
                Task { await viewModel.cleanSelectedBuildArtifacts(mode: .permanent) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These folders will not go to the Trash. You cannot get them back.")
        }
    }

    private var summaryCard: some View {
        let selectedBytes = viewModel.selectedBuildArtifactBytes
        let selectedCount = viewModel.selectedBuildArtifactIDs.count

        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if viewModel.isScanningBuildArtifacts {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(viewModel.buildArtifacts.isEmpty ? "Searching for build outputs…" : "Measuring folder sizes…")
                            .font(.title3.weight(.semibold))
                    }
                    if !viewModel.buildArtifacts.isEmpty {
                        Text("\(viewModel.buildScanMeasuredCount) of \(viewModel.buildArtifacts.count) folders measured · \(ByteFormatting.string(viewModel.buildScanMeasuredBytes)) so far")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else if selectedBytes > 0 {
                    Text(ByteFormatting.string(selectedBytes))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("selected in \(selectedCount) \(selectedCount == 1 ? "folder" : "folders")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if viewModel.buildArtifacts.isEmpty {
                    Text("No build outputs")
                        .font(.title3.weight(.semibold))
                    Text("Nothing was found here yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Nothing selected")
                        .font(.title3.weight(.semibold))
                    Text("Verified outputs are preselected. Tick what you want to clean.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 12) {
                    Menu {
                        Button("Delete Permanently…", role: .destructive) {
                            isConfirmingPermanentDelete = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(selectedBytes == 0 || viewModel.isScanningBuildArtifacts)

                    Button {
                        Task { await viewModel.cleanSelectedBuildArtifacts(mode: .trash) }
                    } label: {
                        Label("Move to Trash", systemImage: "trash")
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(selectedBytes == 0 || viewModel.isScanningBuildArtifacts)
                }

                if !viewModel.buildArtifacts.isEmpty {
                    Text("\(viewModel.buildArtifacts.count) found · \(viewModel.verifiedBuildArtifactCount) verified · \(ByteFormatting.string(viewModel.totalFoundBuildArtifactBytes)) total")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var scanProgressBanner: some View {
        HStack(spacing: 10) {
            if viewModel.buildArtifacts.isEmpty {
                // Discovery phase: the scanner is walking the folder tree.
                ProgressView().controlSize(.small)
                Text(viewModel.buildScanProgressText.isEmpty ? "Looking for build outputs…" : viewModel.buildScanProgressText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                // Measuring phase: every found folder gets a real size via ncdu.
                ProgressView(
                    value: Double(viewModel.buildScanMeasuredCount),
                    total: Double(max(1, viewModel.buildArtifacts.count))
                )
                .frame(width: 140)
                Text("\(viewModel.buildScanMeasuredCount)/\(viewModel.buildArtifacts.count) · \(ByteFormatting.string(viewModel.buildScanMeasuredBytes))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") {
                viewModel.cancelBuildArtifactScan()
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func projectSection(_ group: ProjectGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.secondary)
                Text(group.name)
                    .font(.headline)
                Text(group.path)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(ByteFormatting.string(group.totalBytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, artifact in
                    if index > 0 { Divider().padding(.leading, 52) }
                    BuildArtifactRow(
                        artifact: artifact,
                        isSelected: viewModel.selectedBuildArtifactIDs.contains(artifact.id),
                        onToggle: { viewModel.toggleBuildArtifactSelection(artifact) },
                        onLookInside: { viewModel.startExplorerScan(path: artifact.path) },
                        onReveal: { DiskCleanupService.revealInFinder(path: artifact.path) }
                    )
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.15))
            )
        }
    }

    private var filterToolbar: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $viewModel.buildArtifactFilter) {
                ForEach(BuildArtifactFilter.allCases) { filter in
                    Text(filterTitle(filter)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            Picker("Language", selection: $viewModel.buildEcosystemFilter) {
                Text("All Languages · \(viewModel.buildArtifacts.count)")
                    .tag(BuildEcosystem?.none)
                Divider()
                ForEach(viewModel.buildEcosystemCounts, id: \.0) { ecosystem, count in
                    Label("\(ecosystem.displayName) · \(count)", systemImage: ecosystem.iconName)
                        .tag(BuildEcosystem?.some(ecosystem))
                }
            }
            .pickerStyle(.menu)
            .fixedSize()

            Menu {
                // Scope note: every action touches only the rows the filters currently show.
                Button("Select All") { viewModel.selectAllShownBuildArtifacts() }
                Button("Select Verified") { viewModel.selectVerifiedShownBuildArtifacts() }
                    .disabled(viewModel.filteredVerifiedCount == 0)
                Button("Select Likely") { viewModel.selectLikelyShownBuildArtifacts() }
                    .disabled(viewModel.filteredLikelyCount == 0)
                Divider()
                Button("Deselect Shown") { viewModel.deselectShownBuildArtifacts() }
                    .disabled(viewModel.filteredSelectedCount == 0)
            } label: {
                Label("Select…", systemImage: "checkmark.circle")
            }
            .fixedSize()

            Spacer()
        }
    }

    /// Pinned footer explaining the Verified/Likely badges — always visible while
    /// results are on screen, unaffected by scrolling.
    private var legendBar: some View {
        HStack(spacing: 16) {
            Label("Verified: project file and content signature found", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Label("Likely: weaker evidence, review before cleaning", systemImage: "questionmark.circle")
                .foregroundStyle(.gray)
            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct BuildArtifactRow: View {
    let artifact: BuildArtifact
    let isSelected: Bool
    let onToggle: () -> Void
    let onLookInside: () -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { isSelected }, set: { _ in onToggle() }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(artifact.isScanning)

            Image(systemName: artifact.ecosystem.iconName)
                .frame(width: 22)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(artifact.folderName)
                        .fontWeight(.medium)
                    VerificationBadgePill(verification: artifact.verification)
                }
                Text("\(artifact.ecosystem.displayName) · \(artifact.matchedSignals.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 12)

            if artifact.isScanning {
                ProgressView().controlSize(.small)
            } else if artifact.diskSize == 0 && artifact.itemCount <= 1 {
                Text("empty")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            } else {
                Text(ByteFormatting.string(artifact.diskSize))
                    .font(.body.monospacedDigit().weight(.medium))
            }

            Menu {
                Button("Look Inside", action: onLookInside)
                Button("Show in Finder", action: onReveal)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            if !artifact.isScanning { onToggle() }
        }
    }
}

private struct VerificationBadgePill: View {
    let verification: BuildVerification

    var body: some View {
        Label(verification.title, systemImage: verification.symbolName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(verification.tintColor.opacity(0.15), in: Capsule())
            .foregroundStyle(verification.tintColor)
    }
}
