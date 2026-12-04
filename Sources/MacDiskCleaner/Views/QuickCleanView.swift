import SwiftUI

struct QuickCleanView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isConfirmingPermanentDelete = false

    var body: some View {
        VStack(spacing: 0) {
            headerCard
                .padding(18)

            Divider()

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.developerTargets) { target in
                        DeveloperTargetRow(
                            target: target,
                            isSelected: viewModel.selectedDeveloperTargetIDs.contains(target.id),
                            isWatched: viewModel.hasAutoCleanRule(for: target.path),
                            onToggle: { viewModel.toggleDeveloperTargetSelection(target) },
                            onInspectWithNcdu: {
                                if target.exists {
                                    viewModel.startExplorerScan(path: target.path)
                                }
                            },
                            onAddToWatchlist: {
                                viewModel.addAutoCleanRule(
                                    title: target.title,
                                    path: target.path,
                                    interval: .weekly,
                                    minSizeBytes: AutoCleanMinSizeOption.gb1.rawValue
                                )
                                viewModel.selectedSection = .autoClean
                            },
                            onReveal: {
                                DiskCleanupService.revealInFinder(path: target.path)
                            }
                        )
                    }
                }
                .padding(18)
            }
        }
        .confirmationDialog(
            "Delete the selected folders permanently?",
            isPresented: $isConfirmingPermanentDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently (\(ByteFormatting.string(viewModel.selectedDeveloperBytes)))", role: .destructive) {
                Task {
                    await viewModel.cleanSelectedDeveloperTargets(mode: .permanent)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You cannot undo this. You will not be able to restore the files from the Trash.")
        }
    }

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    Text("Developer Quick Scan")
                        .font(.title3.bold())
                    if viewModel.isScanningDeveloperTargets {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                Text("Scans Xcode, JetBrains, Claude VM, npm/yarn/pnpm, Homebrew and Docker caches with ncdu in seconds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack(spacing: 16) {
                    Label(
                        "Safe Cache: \(ByteFormatting.string(viewModel.safeReclaimableDeveloperBytes))",
                        systemImage: "checkmark.shield.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)

                    if viewModel.totalSessionFreedBytes > 0 {
                        Label(
                            "Freed This Session: \(ByteFormatting.string(viewModel.totalSessionFreedBytes))",
                            systemImage: "sparkles"
                        )
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.blue)
                    }
                }
                .padding(.top, 2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await viewModel.refreshDeveloperTargets()
                        }
                    } label: {
                        Label("Scan Again", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isScanningDeveloperTargets)

                    Button("Select Safe Items") {
                        viewModel.selectAllSafeDeveloperTargets()
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task {
                            await viewModel.cleanSelectedDeveloperTargets(mode: .trash)
                        }
                    } label: {
                        Label(
                            "Move to Trash (\(ByteFormatting.string(viewModel.selectedDeveloperBytes)))",
                            systemImage: "trash.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(viewModel.selectedDeveloperBytes == 0 || viewModel.isScanningDeveloperTargets)

                    Menu {
                        Button(role: .destructive) {
                            isConfirmingPermanentDelete = true
                        } label: {
                            Label("Delete Permanently (rm -rf)", systemImage: "xmark.bin.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 26)
                    .disabled(viewModel.selectedDeveloperBytes == 0 || viewModel.isScanningDeveloperTargets)
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct DeveloperTargetRow: View {
    let target: DeveloperTargetResult
    let isSelected: Bool
    let isWatched: Bool
    let onToggle: () -> Void
    let onInspectWithNcdu: () -> Void
    let onAddToWatchlist: () -> Void
    let onReveal: () -> Void

    var body: some View {
        let runningApps = SafetyAdvisor.runningRelatedApps(for: target.assessment)

        HStack(spacing: 14) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(!target.exists || target.diskSize == 0 || target.assessment.isLockedByDefault)

            Image(systemName: target.iconName)
                .font(.title3)
                .frame(width: 34, height: 34)
                .background(target.assessment.level.tintColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(target.assessment.level.tintColor)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(target.title)
                        .font(.headline)

                    SafetyBadgePill(level: target.assessment.level)

                    if !runningApps.isEmpty && target.exists && target.diskSize > 0 {
                        Label("Open: \(runningApps.joined(separator: ", "))", systemImage: "bolt.horizontal.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                Text(target.assessment.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    Text(target.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let cmd = target.assessment.suggestedTerminalCommand, target.exists {
                        Text("Tip: \(cmd)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }

            Spacer()

            if target.isScanning {
                ProgressView()
                    .controlSize(.small)
            } else if target.exists && target.diskSize > 0 {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(ByteFormatting.string(target.diskSize))
                        .font(.system(.title3, design: .rounded).weight(.bold))

                    HStack(spacing: 6) {
                        Button("Inspect") {
                            onInspectWithNcdu()
                        }
                        .controlSize(.small)

                        Button {
                            onAddToWatchlist()
                        } label: {
                            Image(systemName: isWatched ? "calendar.badge.checkmark" : "calendar.badge.plus")
                        }
                        .controlSize(.small)
                        .help(isWatched ? "In Auto Clean" : "Add to Auto Clean")
                        .disabled(target.assessment.isLockedByDefault)

                        Button {
                            onReveal()
                        } label: {
                            Image(systemName: "folder")
                        }
                        .controlSize(.small)
                        .help("Show in Finder")
                    }
                }
            } else {
                Text("Clean")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary.opacity(0.5), in: Capsule())
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .opacity(target.exists && target.diskSize > 0 ? 1.0 : 0.62)
    }
}

struct SafetyBadgePill: View {
    let level: SafetyLevel

    var body: some View {
        Label(level.title, systemImage: level.symbolName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(level.tintColor.opacity(0.16), in: Capsule())
            .foregroundStyle(level.tintColor)
    }
}
