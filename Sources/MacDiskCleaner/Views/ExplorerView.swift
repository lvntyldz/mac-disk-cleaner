import SwiftUI

struct ExplorerView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isConfirmingPermanentBasketDelete = false

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isScanningExplorer {
                scanningPlaceholder
            } else if viewModel.currentNode != nil {
                toolbar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                Divider()
                HSplitView {
                    mainBody
                        .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
                    inspectorPane
                        .frame(minWidth: 250, idealWidth: 270, maxWidth: 320)
                }
            } else {
                emptyState
            }

            if !viewModel.basketItems.isEmpty {
                Divider()
                basketBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .confirmationDialog(
            "Delete \(viewModel.basketItems.count) items for good?",
            isPresented: $isConfirmingPermanentBasketDelete,
            titleVisibility: .visible
        ) {
            Button("Delete \(ByteFormatting.string(viewModel.basketTotalBytes))", role: .destructive) {
                viewModel.cleanBasket(mode: .permanent)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These files will not go to the Trash. You cannot get them back.")
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                viewModel.navigateUp()
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(viewModel.breadcrumbNodes.count < 2)
            .help("Back")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    let crumbs = viewModel.breadcrumbNodes
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Button(crumb.name) { viewModel.drillInto(crumb) }
                            .buttonStyle(.plain)
                            .fontWeight(idx == crumbs.count - 1 ? .semibold : .regular)
                            .foregroundStyle(idx == crumbs.count - 1 ? .primary : .secondary)
                            .padding(.horizontal, 4)
                    }
                }
            }

            if let current = viewModel.currentNode {
                Text(ByteFormatting.string(current.effectiveSize))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            TextField("Search", text: $viewModel.explorerSearchQuery)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)

            Picker("Filter", selection: $viewModel.safetyFilter) {
                Text("All").tag(SafetyLevel?.none)
                Divider()
                ForEach([SafetyLevel.safe, .caution, .protected], id: \.self) { level in
                    Text(level.title).tag(SafetyLevel?.some(level))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Show only items with this safety label")

            Picker("", selection: $viewModel.explorerLayout) {
                ForEach(ExplorerLayoutMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button {
                viewModel.chooseAndScanDirectory()
            } label: {
                Label("Scan Folder…", systemImage: "folder")
            }
        }
    }

    // MARK: - List / Map

    @ViewBuilder
    private var mainBody: some View {
        let children = viewModel.displayedChildren
        let parentTotal = max(1, viewModel.currentNode?.effectiveSize ?? 1)

        if children.isEmpty {
            ContentUnavailableView(
                viewModel.explorerSearchQuery.isEmpty ? "This Folder Is Empty" : "No Results",
                systemImage: viewModel.explorerSearchQuery.isEmpty ? "folder" : "magnifyingglass"
            )
        } else {
            switch viewModel.explorerLayout {
            case .list:
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(children) { item in
                            ExplorerNodeRow(
                                node: item,
                                parentSize: parentTotal,
                                isFocused: viewModel.focusedNode?.id == item.id,
                                inBasket: viewModel.isInBasket(item),
                                onSelect: { viewModel.focusedNode = item },
                                onDrillDown: { viewModel.drillInto(item) },
                                onToggleBasket: { viewModel.toggleBasket(for: item) },
                                onReveal: { DiskCleanupService.revealInFinder(path: item.path) },
                                onTrash: { viewModel.deleteSingleNode(item, mode: .trash) },
                                scheduledInterval: viewModel.autoCleanRule(for: item.path)?.interval,
                                onSchedule: { interval in
                                    viewModel.focusedNode = item
                                    viewModel.addAutoCleanRule(
                                        title: item.name,
                                        path: item.path,
                                        interval: interval,
                                        minSizeBytes: AutoCleanMinSizeOption.anySize.rawValue,
                                        openSchedules: false
                                    )
                                }
                            )
                        }
                    }
                    .padding(8)
                }
            case .map:
                TreemapView(
                    nodes: children,
                    focusedNode: viewModel.focusedNode,
                    isInBasket: { viewModel.isInBasket($0) },
                    isActionLocked: {
                        SafetyAdvisor.assess(path: $0.path).isLockedByDefault
                            || $0.path == viewModel.scannedRootNode?.path
                    },
                    onSelect: { viewModel.focusedNode = $0 },
                    onDrillDown: { viewModel.drillInto($0) },
                    onToggleBasket: { viewModel.toggleBasket(for: $0) },
                    onRevealInFinder: { DiskCleanupService.revealInFinder(path: $0.path) },
                    onMoveToTrash: { viewModel.deleteSingleNode($0, mode: .trash) }
                )
                .padding(10)
            }
        }
    }

    // MARK: - Inspector

    private var inspectorPane: some View {
        ScrollView {
            if let node = viewModel.focusedNode ?? viewModel.currentNode {
                let assessment = SafetyAdvisor.assess(path: node.path)
                let runningApps = SafetyAdvisor.runningRelatedApps(for: assessment)
                let isLocked = assessment.isLockedByDefault
                let isScanRoot = node.path == viewModel.scannedRootNode?.path

                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(assessment.level.tintColor)
                        Text(node.name)
                            .font(.headline)
                            .lineLimit(3)
                        Text(ByteFormatting.string(node.effectiveSize))
                            .font(.title2.weight(.semibold).monospacedDigit())
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            SafetyBadgePill(level: assessment.level)
                            Text(assessment.category)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(assessment.explanation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !runningApps.isEmpty {
                        Label("\(runningApps.joined(separator: ", ")) is open. Close it before you delete.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if let cmd = assessment.suggestedTerminalCommand {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Better way to clean:")
                                .font(.caption.weight(.semibold))
                            Text(cmd)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    VStack(spacing: 8) {
                        Button(role: .destructive) {
                            viewModel.deleteSingleNode(node, mode: .trash)
                        } label: {
                            Label("Move to Trash", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(isLocked || isScanRoot)

                        Button {
                            viewModel.toggleBasket(for: node)
                        } label: {
                            Text(viewModel.isInBasket(node) ? "Remove from Selection" : "Add to Selection")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(isLocked || isScanRoot)

                        if node.isDirectory {
                            ScheduleMenu(node: node, viewModel: viewModel)
                        }

                        Menu {
                            if node.isDirectory && node.path != viewModel.currentDirectoryPath {
                                Button("Open Folder") { viewModel.drillInto(node) }
                            }
                            Button("Show in Finder") { DiskCleanupService.revealInFinder(path: node.path) }
                            Button("Open in Terminal") { DiskCleanupService.openInTerminal(path: node.path) }
                        } label: {
                            Text("More")
                                .frame(maxWidth: .infinity)
                        }

                        if isLocked {
                            Text("This item is locked to protect your data.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(node.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - States

    private var scanningPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("Scanning…")
                .font(.title3.weight(.semibold))
            Text(viewModel.explorerProgressText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: 420)
            Button("Cancel") { viewModel.cancelExplorerScan() }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 24) {
            VStack(spacing: 6) {
                Text("What do you want to look at?")
                    .font(.title2.bold())
                Text("Scan a folder to see what takes up space inside it.")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                ScanTile(title: "Home Folder", icon: "house") {
                    viewModel.startExplorerScan(path: NSHomeDirectory())
                }
                ScanTile(title: "Library", icon: "books.vertical") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Library")
                }
                ScanTile(title: "Downloads", icon: "arrow.down.circle") {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Downloads")
                }
                ScanTile(title: "Other Folder…", icon: "folder") {
                    viewModel.chooseAndScanDirectory()
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var basketBar: some View {
        HStack(spacing: 12) {
            Text("\(viewModel.basketItems.count) selected")
                .font(.headline)
            Text(ByteFormatting.string(viewModel.basketTotalBytes))
                .foregroundStyle(.secondary)

            Spacer()

            Button("Clear") { viewModel.clearBasket() }

            Menu {
                Menu("Schedule Selected Folders") {
                    ForEach(AutoCleanInterval.allCases) { interval in
                        Button(interval.title) { viewModel.scheduleBasketFolders(interval: interval) }
                    }
                }
                Divider()
                Button("Delete Permanently…", role: .destructive) {
                    isConfirmingPermanentBasketDelete = true
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button {
                viewModel.cleanBasket(mode: .trash)
            } label: {
                Label("Move to Trash", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

private struct ScanTile: View {
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.callout.weight(.medium))
            }
            .frame(width: 130, height: 100)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHovered ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct ExplorerNodeRow: View {
    let node: DiskNode
    let parentSize: Int64
    let isFocused: Bool
    let inBasket: Bool
    let onSelect: () -> Void
    let onDrillDown: () -> Void
    let onToggleBasket: () -> Void
    let onReveal: () -> Void
    let onTrash: () -> Void
    let scheduledInterval: AutoCleanInterval?
    let onSchedule: (AutoCleanInterval) -> Void

    var body: some View {
        let assessment = SafetyAdvisor.assess(path: node.path)
        let isLocked = assessment.isLockedByDefault
        let ratio = min(1.0, max(0.0, Double(node.effectiveSize) / Double(max(1, parentSize))))

        HStack(spacing: 10) {
            if isLocked {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help("Locked to protect your data")
            } else {
                Toggle("", isOn: Binding(get: { inBasket }, set: { _ in onToggleBasket() }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(width: 16)
            }

            Image(systemName: node.isDirectory ? "folder.fill" : "doc")
                .foregroundStyle(node.isDirectory ? Color.accentColor : .secondary)
                .frame(width: 18)

            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)

            if assessment.level == .safe || assessment.level == .caution {
                SafetyBadgePill(level: assessment.level)
            }

            if let scheduledInterval {
                Image(systemName: "calendar.badge.clock")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .help("Cleaned on a schedule: \(scheduledInterval.title)")
            }

            Spacer(minLength: 8)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    Capsule()
                        .fill(Color.accentColor.opacity(0.6))
                        .frame(width: max(2, geo.size.width * ratio))
                }
            }
            .frame(width: 70, height: 5)

            Text(ByteFormatting.string(node.effectiveSize))
                .font(.callout.monospacedDigit())
                .frame(width: 76, alignment: .trailing)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .opacity(node.isDirectory ? 1 : 0)
                .frame(width: 10)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isFocused ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if node.isDirectory { onDrillDown() }
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            if node.isDirectory {
                Button("Open Folder", action: onDrillDown)
            }
            Button("Show in Finder", action: onReveal)
            Divider()
            Button(inBasket ? "Remove from Selection" : "Add to Selection", action: onToggleBasket)
                .disabled(isLocked)
            Button("Move to Trash", role: .destructive, action: onTrash)
                .disabled(isLocked)
            if node.isDirectory {
                Divider()
                Menu(scheduledInterval == nil ? "Schedule Cleanup" : "Change Schedule") {
                    ForEach(AutoCleanInterval.allCases) { interval in
                        Button {
                            onSchedule(interval)
                        } label: {
                            if interval == scheduledInterval {
                                Label(interval.title, systemImage: "checkmark")
                            } else {
                                Text(interval.title)
                            }
                        }
                    }
                }
                .disabled(!SafetyAdvisor.canSchedule(path: node.path))
            }
        }
    }
}

/// The "Schedule Cleanup" button in the inspector. It adds the folder to
/// Schedules with the chosen interval, or shows the schedule it already has.
private struct ScheduleMenu: View {
    let node: DiskNode
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let rule = viewModel.autoCleanRule(for: node.path)
        let canSchedule = SafetyAdvisor.canSchedule(path: node.path)

        Menu {
            Section("Empty this folder") {
                ForEach(AutoCleanInterval.allCases) { interval in
                    Button {
                        viewModel.addAutoCleanRule(
                            title: node.name,
                            path: node.path,
                            interval: interval,
                            minSizeBytes: AutoCleanMinSizeOption.anySize.rawValue,
                            openSchedules: false
                        )
                    } label: {
                        if interval == rule?.interval {
                            Label(interval.title, systemImage: "checkmark")
                        } else {
                            Text(interval.title)
                        }
                    }
                }
            }
            if let rule {
                Divider()
                Button("Open in Schedules") { viewModel.selectedSection = .autoClean }
                Button("Remove from Schedules", role: .destructive) {
                    viewModel.removeAutoCleanRule(id: rule.id)
                }
            }
        } label: {
            Label(
                rule.map { "Scheduled · \($0.interval.title)" } ?? "Schedule Cleanup",
                systemImage: rule == nil ? "calendar.badge.plus" : "calendar.badge.clock"
            )
            .frame(maxWidth: .infinity)
        }
        .disabled(!canSchedule)
        .help(canSchedule
              ? "Empty this folder again and again on a schedule"
              : "Locked and personal folders cannot be cleaned on a schedule")
    }
}
