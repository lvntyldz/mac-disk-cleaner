import SwiftUI

struct QuickCleanView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isConfirmingPermanentDelete = false

    private var foundTargets: [DeveloperTargetResult] {
        viewModel.developerTargets.filter { ($0.exists && $0.diskSize > 0) || $0.isScanning }
    }

    private var missingTargets: [DeveloperTargetResult] {
        viewModel.developerTargets.filter { !$0.isScanning && (!$0.exists || $0.diskSize == 0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Clean Up",
                subtitle: "Developer tools keep big caches. They are safe to remove and come back when needed."
            ) {
                Button {
                    Task { await viewModel.refreshDeveloperTargets() }
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isScanningDeveloperTargets)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summaryCard

                    if !builtInTargets.isEmpty {
                        targetList(builtInTargets)
                    }

                    if !scheduledTargets.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Your Scheduled Folders")
                                    .font(.headline)
                                Text("Clean them now without waiting. Only what is inside each folder is removed.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Edit Schedules") { viewModel.selectedSection = .autoClean }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                            targetList(scheduledTargets)
                        }
                    }

                    if !missingTargets.isEmpty && !viewModel.isScanningDeveloperTargets {
                        Text("Not found on this Mac: \(missingTargets.map(\.title).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .confirmationDialog(
            "Delete \(viewModel.selectedDeveloperTargetIDs.count) \(viewModel.selectedDeveloperTargetIDs.count == 1 ? "folder" : "folders") for good?",
            isPresented: $isConfirmingPermanentDelete,
            titleVisibility: .visible
        ) {
            Button("Delete \(ByteFormatting.string(viewModel.selectedDeveloperBytes))", role: .destructive) {
                Task { await viewModel.cleanSelectedDeveloperTargets(mode: .permanent) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These files will not go to the Trash. You cannot get them back.")
        }
    }

    private var builtInTargets: [DeveloperTargetResult] {
        foundTargets.filter { !$0.isScheduledFolder }
    }

    private var scheduledTargets: [DeveloperTargetResult] {
        foundTargets.filter(\.isScheduledFolder)
    }

    private func targetList(_ targets: [DeveloperTargetResult]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                if index > 0 { Divider().padding(.leading, 52) }
                DeveloperTargetRow(
                    target: target,
                    isSelected: viewModel.selectedDeveloperTargetIDs.contains(target.id),
                    isScheduled: viewModel.hasAutoCleanRule(for: target.path),
                    onToggle: { viewModel.toggleDeveloperTargetSelection(target) },
                    onLookInside: { viewModel.startExplorerScan(path: target.path) },
                    onSchedule: {
                        // Already scheduled: only open Schedules, do not change the interval.
                        guard !viewModel.hasAutoCleanRule(for: target.path) else {
                            viewModel.selectedSection = .autoClean
                            return
                        }
                        viewModel.addAutoCleanRule(
                            title: target.title,
                            path: target.path,
                            interval: .weekly,
                            minSizeBytes: AutoCleanMinSizeOption.gb1.rawValue
                        )
                        viewModel.selectedSection = .autoClean
                    },
                    onReveal: { DiskCleanupService.revealInFinder(path: target.path) }
                )
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.15))
        )
    }

    private var summaryCard: some View {
        let selectedBytes = viewModel.selectedDeveloperBytes
        let selectedCount = viewModel.selectedDeveloperTargetIDs.count

        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if viewModel.isScanningDeveloperTargets && selectedBytes == 0 {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Checking your caches…")
                            .font(.title3.weight(.semibold))
                    }
                } else if selectedBytes > 0 {
                    Text(ByteFormatting.string(selectedBytes))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("selected in \(selectedCount) \(selectedCount == 1 ? "folder" : "folders")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if foundTargets.isEmpty {
                    Text("All clean")
                        .font(.title3.weight(.semibold))
                    Text("No large caches were found.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Nothing selected")
                        .font(.title3.weight(.semibold))
                    Text("Tick the folders you want to clean.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(role: .destructive) {
                isConfirmingPermanentDelete = true
            } label: {
                Label("Delete", systemImage: "xmark.bin")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(selectedBytes == 0 || viewModel.isScanningDeveloperTargets)

            Button {
                Task { await viewModel.cleanSelectedDeveloperTargets(mode: .trash) }
            } label: {
                Label("Move to Trash", systemImage: "trash")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(selectedBytes == 0 || viewModel.isScanningDeveloperTargets)
        }
        .padding(18)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct DeveloperTargetRow: View {
    let target: DeveloperTargetResult
    let isSelected: Bool
    let isScheduled: Bool
    let onToggle: () -> Void
    let onLookInside: () -> Void
    let onSchedule: () -> Void
    let onReveal: () -> Void

    var body: some View {
        let runningApps = SafetyAdvisor.runningRelatedApps(for: target.assessment)
        let isSafe = target.assessment.level == .safe
        let isLocked = target.assessment.isLockedByDefault

        HStack(spacing: 12) {
            if target.isCommandOnly {
                // Cleaned with its own command, so it cannot be ticked.
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help("Clean this with its own command")
            } else {
                Toggle("", isOn: Binding(get: { isSelected }, set: { _ in onToggle() }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(target.isScanning || isLocked)
            }

            Image(systemName: target.iconName)
                .frame(width: 22)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(target.title)
                    if !isSafe && !target.isScheduledFolder {
                        SafetyBadgePill(level: target.assessment.level)
                    }
                }
                Group {
                    if !runningApps.isEmpty {
                        Text("\(runningApps.joined(separator: ", ")) is open. Close it first for a clean result.")
                            .foregroundStyle(.orange)
                    } else if isSafe || target.isScheduledFolder {
                        Text(target.subtitle)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(target.assessment.explanation)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .lineLimit(2)

                if let command = target.cleanCommand {
                    HStack(spacing: 8) {
                        Text(command)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                        Button("Copy") { DiskCleanupService.copyToClipboard(command) }
                        Button("Run in Terminal") { DiskCleanupService.runInTerminal(command: command) }
                    }
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 12)

            if target.isScanning {
                ProgressView().controlSize(.small)
            } else {
                Text(ByteFormatting.string(target.diskSize))
                    .font(.body.monospacedDigit().weight(.medium))
            }

            Menu {
                Button("Look Inside", action: onLookInside)
                Button("Show in Finder", action: onReveal)
                Divider()
                Button(isScheduled ? "Edit Schedule" : "Clean Every Week", action: onSchedule)
                    .disabled(isLocked || target.isCommandOnly)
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
            if !target.isScanning && !isLocked && !target.isCommandOnly { onToggle() }
        }
    }
}

struct SafetyBadgePill: View {
    let level: SafetyLevel

    var body: some View {
        Text(level.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(level.tintColor.opacity(0.15), in: Capsule())
            .foregroundStyle(level.tintColor)
    }
}
