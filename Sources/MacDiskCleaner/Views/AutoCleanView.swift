import SwiftUI

struct AutoCleanView: View {
    @ObservedObject var viewModel: AppViewModel

    private let home = NSHomeDirectory()

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    presetsBar

                    if viewModel.autoCleanRules.isEmpty {
                        emptyRulesPlaceholder
                            .padding(.top, 20)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.autoCleanRules) { rule in
                                AutoCleanRuleCard(
                                    rule: rule,
                                    currentBytes: viewModel.autoCleanFolderSizes[rule.id] ?? 0,
                                    onUpdate: { viewModel.updateAutoCleanRule($0) },
                                    onRunNow: {
                                        Task {
                                            await viewModel.runAutoCleanRuleNow(id: rule.id)
                                        }
                                    },
                                    onRemove: { viewModel.removeAutoCleanRule(id: rule.id) },
                                    onReveal: { DiskCleanupService.revealInFinder(path: rule.path) }
                                )
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
        .onAppear {
            Task {
                await viewModel.refreshAutoCleanFolderSizes()
            }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.title2)
                        .foregroundStyle(.blue)
                    Text("Auto Clean: Watched Folders & Scheduled Cleanup")
                        .font(.title3.bold())
                    if viewModel.isRefreshingAutoCleanSizes {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                Text("Watches the folders you choose every day, week or month. It cleans them when the related app is closed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 10) {
                Button {
                    Task {
                        await viewModel.refreshAutoCleanFolderSizes()
                        await viewModel.evaluateDueAutoCleanRules()
                    }
                } label: {
                    Label("Check Now", systemImage: "arrow.clockwise")
                }

                Button {
                    viewModel.chooseFolderForAutoClean()
                } label: {
                    Label("Add Folder...", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var presetsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add a Ready Template with One Click")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    PresetAddChip(
                        title: "Xcode DerivedData (Weekly)",
                        icon: "hammer.fill",
                        isAdded: viewModel.hasAutoCleanRule(for: "\(home)/Library/Developer/Xcode/DerivedData")
                    ) {
                        viewModel.addAutoCleanRule(
                            title: "Xcode DerivedData",
                            path: "\(home)/Library/Developer/Xcode/DerivedData",
                            interval: .weekly,
                            minSizeBytes: AutoCleanMinSizeOption.gb1.rawValue
                        )
                    }

                    PresetAddChip(
                        title: "JetBrains Caches (Monthly)",
                        icon: "cpu.fill",
                        isAdded: viewModel.hasAutoCleanRule(for: "\(home)/Library/Caches/JetBrains")
                    ) {
                        viewModel.addAutoCleanRule(
                            title: "JetBrains Caches",
                            path: "\(home)/Library/Caches/JetBrains",
                            interval: .monthly,
                            minSizeBytes: AutoCleanMinSizeOption.gb1.rawValue
                        )
                    }

                    PresetAddChip(
                        title: "Claude VM (Monthly)",
                        icon: "desktopcomputer",
                        isAdded: viewModel.hasAutoCleanRule(for: "\(home)/Library/Application Support/Claude/vm_bundles")
                    ) {
                        viewModel.addAutoCleanRule(
                            title: "Claude Local VM",
                            path: "\(home)/Library/Application Support/Claude/vm_bundles",
                            interval: .monthly,
                            minSizeBytes: AutoCleanMinSizeOption.gb5.rawValue
                        )
                    }

                    PresetAddChip(
                        title: "Homebrew Cache (Every 2 Weeks)",
                        icon: "mug.fill",
                        isAdded: viewModel.hasAutoCleanRule(for: "\(home)/Library/Caches/Homebrew")
                    ) {
                        viewModel.addAutoCleanRule(
                            title: "Homebrew Cache",
                            path: "\(home)/Library/Caches/Homebrew",
                            interval: .biweekly,
                            minSizeBytes: AutoCleanMinSizeOption.mb500.rawValue
                        )
                    }

                    PresetAddChip(
                        title: "npm Cache (Monthly)",
                        icon: "shippingbox.fill",
                        isAdded: viewModel.hasAutoCleanRule(for: "\(home)/.npm/_cacache")
                    ) {
                        viewModel.addAutoCleanRule(
                            title: "npm Package Cache",
                            path: "\(home)/.npm/_cacache",
                            interval: .monthly,
                            minSizeBytes: AutoCleanMinSizeOption.gb1.rawValue
                        )
                    }
                }
            }
        }
    }

    private var emptyRulesPlaceholder: some View {
        ContentUnavailableView(
            "No Auto Clean Rules Yet",
            systemImage: "calendar.badge.plus",
            description: Text("Click one of the ready templates above (for example, Weekly Xcode DerivedData), or use 'Add Folder...' to pick any folder.")
        )
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

private struct PresetAddChip: View {
    let title: String
    let icon: String
    let isAdded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isAdded ? "checkmark.circle.fill" : icon)
                    .foregroundStyle(isAdded ? .green : .accentColor)
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                isAdded ? Color.green.opacity(0.14) : Color.accentColor.opacity(0.12),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(isAdded)
    }
}

private struct AutoCleanRuleCard: View {
    let rule: AutoCleanRule
    let currentBytes: Int64
    let onUpdate: (AutoCleanRule) -> Void
    let onRunNow: () -> Void
    let onRemove: () -> Void
    let onReveal: () -> Void

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { rule.isEnabled },
                        set: { newVal in
                            var copy = rule
                            copy.isEnabled = newVal
                            onUpdate(copy)
                        }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(rule.title)
                            .font(.headline)

                        SafetyBadgePill(level: SafetyAdvisor.assess(path: rule.path).level)

                        if rule.totalFreedBytes > 0 {
                            Text("Total freed: +\(ByteFormatting.string(rule.totalFreedBytes))")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.15), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }

                    Text(rule.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("Now: \(ByteFormatting.string(currentBytes))")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))

                    Text("Next: \(Self.relativeFormatter.localizedString(for: rule.nextDueDate, relativeTo: Date()))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("Every:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "",
                        selection: Binding(
                            get: { rule.interval },
                            set: { newInterval in
                                var copy = rule
                                copy.interval = newInterval
                                onUpdate(copy)
                            }
                        )
                    ) {
                        ForEach(AutoCleanInterval.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 125)
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Text("If:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "",
                        selection: Binding(
                            get: { AutoCleanMinSizeOption(rawValue: rule.minSizeBytes) ?? .anySize },
                            set: { newMin in
                                var copy = rule
                                copy.minSizeBytes = newMin.rawValue
                                onUpdate(copy)
                            }
                        )
                    ) {
                        ForEach(AutoCleanMinSizeOption.allCases) { opt in
                            Text(opt.title).tag(opt)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    Text("Method:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(
                        "",
                        selection: Binding(
                            get: { rule.deletionMode },
                            set: { newMode in
                                var copy = rule
                                copy.deletionMode = newMode
                                onUpdate(copy)
                            }
                        )
                    ) {
                        Text("Trash").tag(DeletionMode.trash)
                        Text("Delete Permanently").tag(DeletionMode.permanent)
                    }
                    .labelsHidden()
                    .frame(width: 115)
                    .controlSize(.small)
                }

                Toggle(
                    "Wait if app is open",
                    isOn: Binding(
                        get: { rule.deferIfAppRunning },
                        set: { val in
                            var copy = rule
                            copy.deferIfAppRunning = val
                            onUpdate(copy)
                        }
                    )
                )
                .font(.caption)
                .controlSize(.small)

                Spacer()

                Button("Clean Now", action: onRunNow)
                    .controlSize(.small)

                Button(action: onReveal) {
                    Image(systemName: "folder")
                }
                .controlSize(.small)
                .help("Show in Finder")

                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Remove Rule")
            }

            if let note = rule.lastStatusNote {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Status: \(note)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let last = rule.lastCleanedAt {
                        Text("• Last run: \(Self.relativeFormatter.localizedString(for: last, relativeTo: Date()))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(rule.isEnabled ? Color.blue.opacity(0.35) : Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .opacity(rule.isEnabled ? 1.0 : 0.65)
    }
}
