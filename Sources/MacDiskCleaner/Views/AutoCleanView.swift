import SwiftUI

private struct ScheduleSuggestion: Identifiable {
    let title: String
    let detail: String
    let icon: String
    let path: String
    let interval: AutoCleanInterval
    let minSize: AutoCleanMinSizeOption

    var id: String { path }
}

struct AutoCleanView: View {
    @ObservedObject var viewModel: AppViewModel

    private var suggestions: [ScheduleSuggestion] {
        let home = NSHomeDirectory()
        return [
            ScheduleSuggestion(title: "Xcode DerivedData", detail: "Weekly, if over 1 GB", icon: "hammer",
                               path: "\(home)/Library/Developer/Xcode/DerivedData", interval: .weekly, minSize: .gb1),
            ScheduleSuggestion(title: "Homebrew Cache", detail: "Every 2 weeks, if over 500 MB", icon: "mug",
                               path: "\(home)/Library/Caches/Homebrew", interval: .biweekly, minSize: .mb500),
            ScheduleSuggestion(title: "npm Cache", detail: "Monthly, if over 1 GB", icon: "shippingbox",
                               path: "\(home)/.npm/_cacache", interval: .monthly, minSize: .gb1),
            ScheduleSuggestion(title: "JetBrains Caches", detail: "Monthly, if over 1 GB", icon: "cpu",
                               path: "\(home)/Library/Caches/JetBrains", interval: .monthly, minSize: .gb1),
            ScheduleSuggestion(title: "Claude Local VM", detail: "Monthly, if over 5 GB", icon: "desktopcomputer",
                               path: "\(home)/Library/Application Support/Claude/vm_bundles", interval: .monthly, minSize: .gb5)
        ]
        .filter { !viewModel.hasAutoCleanRule(for: $0.path) && FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                title: "Schedules",
                subtitle: "Clean folders on a regular schedule. Files go to the Trash, and the app waits if a related app is open."
            ) {
                Button {
                    viewModel.chooseFolderForAutoClean()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if viewModel.autoCleanRules.isEmpty {
                        ContentUnavailableView(
                            "No Schedules Yet",
                            systemImage: "calendar.badge.plus",
                            description: Text("Pick a suggestion below, or add any folder.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        groupBox {
                            ForEach(Array(viewModel.autoCleanRules.enumerated()), id: \.element.id) { index, rule in
                                if index > 0 { Divider() }
                                ScheduleRow(
                                    rule: rule,
                                    currentBytes: viewModel.autoCleanFolderSizes[rule.id] ?? 0,
                                    onUpdate: { viewModel.updateAutoCleanRule($0) },
                                    onRunNow: { Task { await viewModel.runAutoCleanRuleNow(id: rule.id) } },
                                    onRemove: { viewModel.removeAutoCleanRule(id: rule.id) },
                                    onReveal: { DiskCleanupService.revealInFinder(path: rule.path) }
                                )
                            }
                        }
                    }

                    if !suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Suggestions")
                                .font(.headline)
                            groupBox {
                                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { Divider() }
                                    HStack(spacing: 12) {
                                        Image(systemName: item.icon)
                                            .frame(width: 22)
                                            .foregroundStyle(.secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                            Text(item.detail)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("Add") {
                                            viewModel.addAutoCleanRule(
                                                title: item.title,
                                                path: item.path,
                                                interval: item.interval,
                                                minSizeBytes: item.minSize.rawValue
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            Task { await viewModel.refreshAutoCleanFolderSizes() }
        }
    }

    private func groupBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.15))
            )
    }
}

private struct ScheduleRow: View {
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

    private var statusLine: String {
        guard rule.isEnabled else { return "Paused" }
        let next = Self.relativeFormatter.localizedString(for: rule.nextDueDate, relativeTo: Date())
        if let note = rule.lastStatusNote, note != "Just added" {
            return "Next run \(next) · Last time: \(note)"
        }
        return "Next run \(next)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: binding(\.isEnabled))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help(rule.isEnabled ? "Pause this schedule" : "Turn this schedule on")

            VStack(alignment: .leading, spacing: 3) {
                Text(rule.title)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Text(ByteFormatting.string(currentBytes))
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 70, alignment: .trailing)

            Picker("", selection: binding(\.interval)) {
                ForEach(AutoCleanInterval.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .help("How often")

            Picker("", selection: Binding(
                get: { AutoCleanMinSizeOption(rawValue: rule.minSizeBytes) ?? .anySize },
                set: { newValue in
                    var copy = rule
                    copy.minSizeBytes = newValue.rawValue
                    onUpdate(copy)
                }
            )) {
                ForEach(AutoCleanMinSizeOption.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .help("Only clean when the folder is bigger than this")

            Menu {
                Button("Clean Now", action: onRunNow)
                Button("Show in Finder", action: onReveal)
                Divider()
                Button("Remove Schedule", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .opacity(rule.isEnabled ? 1 : 0.6)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AutoCleanRule, Value>) -> Binding<Value> {
        Binding(
            get: { rule[keyPath: keyPath] },
            set: { newValue in
                var copy = rule
                copy[keyPath: keyPath] = newValue
                onUpdate(copy)
            }
        )
    }
}
