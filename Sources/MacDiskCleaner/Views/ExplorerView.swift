import SwiftUI

struct ExplorerView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isConfirmingPermanentBasketDelete = false

    var body: some View {
        VStack(spacing: 0) {
            explorerToolbar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

            Divider()

            if viewModel.isScanningExplorer {
                scanningPlaceholder
            } else if viewModel.currentNode != nil {
                HSplitView {
                    mainExplorerBody
                        .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)

                    inspectorPane
                        .frame(width: 295)
                }
            } else {
                emptyExplorerState
            }

            if !viewModel.basketItems.isEmpty {
                Divider()
                basketActionBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .confirmationDialog(
            "Delete \(viewModel.basketItems.count) items in the Cleanup Basket permanently?",
            isPresented: $isConfirmingPermanentBasketDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently (\(ByteFormatting.string(viewModel.basketTotalBytes)))", role: .destructive) {
                viewModel.cleanBasket(mode: .permanent)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Permanently deleted files do not go to the Trash. You cannot get them back.")
        }
    }

    private var explorerToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    viewModel.navigateUp()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(viewModel.breadcrumbNodes.count < 2)
                .help("Go to Parent Folder")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(viewModel.breadcrumbNodes.enumerated()), id: \.element.id) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Button {
                                viewModel.drillInto(crumb)
                            } label: {
                                Text(crumb.name)
                                    .font(.subheadline.weight(idx == viewModel.breadcrumbNodes.count - 1 ? .bold : .regular))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        idx == viewModel.breadcrumbNodes.count - 1
                                            ? Color.accentColor.opacity(0.15)
                                            : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Picker("View", selection: $viewModel.explorerLayout) {
                    ForEach(ExplorerLayoutMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 270)

                Button {
                    viewModel.chooseAndScanDirectory()
                } label: {
                    Label("Choose Folder...", systemImage: "folder.badge.plus")
                }
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter this folder...", text: $viewModel.explorerSearchQuery)
                        .textFieldStyle(.plain)
                    if !viewModel.explorerSearchQuery.isEmpty {
                        Button {
                            viewModel.explorerSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
                .frame(maxWidth: 260)

                FilterChip(title: "All", isSelected: viewModel.safetyFilter == nil, color: .accentColor) {
                    viewModel.safetyFilter = nil
                }
                FilterChip(title: "Safe", isSelected: viewModel.safetyFilter == .safe, color: .green) {
                    viewModel.safetyFilter = (viewModel.safetyFilter == .safe) ? nil : .safe
                }
                FilterChip(title: "Caution", isSelected: viewModel.safetyFilter == .caution, color: .orange) {
                    viewModel.safetyFilter = (viewModel.safetyFilter == .caution) ? nil : .caution
                }
                FilterChip(title: "Risky • Locked", isSelected: viewModel.safetyFilter == .protected, color: .red) {
                    viewModel.safetyFilter = (viewModel.safetyFilter == .protected) ? nil : .protected
                }

                Spacer()

                if let current = viewModel.currentNode {
                    Text("Total: \(ByteFormatting.string(current.effectiveSize)) • \(current.children.count) items")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var mainExplorerBody: some View {
        let children = viewModel.displayedChildren
        let parentTotal = max(1, viewModel.currentNode?.effectiveSize ?? 1)

        switch viewModel.explorerLayout {
        case .split:
            VSplitView {
                nodeListView(children: children, parentTotal: parentTotal)
                    .frame(minHeight: 190)

                TreemapView(
                    nodes: children,
                    focusedNode: viewModel.focusedNode,
                    isInBasket: { viewModel.isInBasket($0) },
                    onSelect: { viewModel.focusedNode = $0 },
                    onDrillDown: { viewModel.drillInto($0) },
                    onToggleBasket: { viewModel.toggleBasket(for: $0) },
                    onRevealInFinder: { DiskCleanupService.revealInFinder(path: $0.path) },
                    onMoveToTrash: { viewModel.deleteSingleNode($0, mode: .trash) }
                )
                .padding(8)
                .frame(minHeight: 180)
            }
        case .listOnly:
            nodeListView(children: children, parentTotal: parentTotal)
        case .treemapOnly:
            TreemapView(
                nodes: children,
                focusedNode: viewModel.focusedNode,
                isInBasket: { viewModel.isInBasket($0) },
                onSelect: { viewModel.focusedNode = $0 },
                onDrillDown: { viewModel.drillInto($0) },
                onToggleBasket: { viewModel.toggleBasket(for: $0) },
                onRevealInFinder: { DiskCleanupService.revealInFinder(path: $0.path) },
                onMoveToTrash: { viewModel.deleteSingleNode($0, mode: .trash) }
            )
            .padding(10)
        }
    }

    private func nodeListView(children: [DiskNode], parentTotal: Int64) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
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
                        onTrash: { viewModel.deleteSingleNode(item, mode: .trash) }
                    )
                }
            }
            .padding(10)
        }
    }

    private var inspectorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Smart Safety Guide")
                    .font(.headline)

                if let node = viewModel.focusedNode ?? viewModel.currentNode {
                    let assessment = SafetyAdvisor.assess(path: node.path)
                    let runningApps = SafetyAdvisor.runningRelatedApps(for: assessment)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                                .font(.title2)
                                .foregroundStyle(assessment.level.tintColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.name)
                                    .font(.headline)
                                    .lineLimit(2)
                                Text(ByteFormatting.string(node.effectiveSize))
                                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        SafetyBadgePill(level: assessment.level)

                        Text(assessment.category)
                            .font(.subheadline.weight(.semibold))

                        Text(assessment.explanation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if !runningApps.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.bubble.fill")
                                    .foregroundStyle(.orange)
                                Text("\(runningApps.joined(separator: ", ")) is open now. Please close the app before you delete.")
                                    .font(.caption)
                            }
                            .padding(8)
                            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if let cmd = assessment.suggestedTerminalCommand {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Suggested Terminal Command:")
                                    .font(.caption.weight(.semibold))
                                Text(cmd)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Details")
                            .font(.subheadline.weight(.semibold))
                        LabeledContent("Size on Disk", value: ByteFormatting.string(node.diskSize))
                            .font(.caption)
                        LabeledContent("File Size", value: ByteFormatting.string(node.apparentSize))
                            .font(.caption)
                        LabeledContent("Total Items", value: "\(node.itemCount)")
                            .font(.caption)

                        Text(node.path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 4)
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))

                    VStack(spacing: 8) {
                        if node.isDirectory && node.path != viewModel.currentDirectoryPath {
                            Button {
                                viewModel.drillInto(node)
                            } label: {
                                Label("Open Folder", systemImage: "arrow.right.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.regular)
                        }

                        Button {
                            viewModel.toggleBasket(for: node)
                        } label: {
                            Label(
                                viewModel.isInBasket(node) ? "Remove from Basket" : "Add to Cleanup Basket",
                                systemImage: viewModel.isInBasket(node) ? "minus.circle.fill" : "plus.circle.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(assessment.isLockedByDefault)

                        if node.isDirectory {
                            Button {
                                viewModel.addAutoCleanRule(
                                    title: node.name,
                                    path: node.path,
                                    interval: .weekly,
                                    minSizeBytes: AutoCleanMinSizeOption.anySize.rawValue
                                )
                                viewModel.selectedSection = .autoClean
                            } label: {
                                Label(
                                    viewModel.hasAutoCleanRule(for: node.path) ? "In Auto Clean (Edit)" : "Add to Weekly Auto Clean",
                                    systemImage: "calendar.badge.clock"
                                )
                                .frame(maxWidth: .infinity)
                            }
                            .disabled(assessment.isLockedByDefault)
                        }

                        HStack(spacing: 8) {
                            Button {
                                DiskCleanupService.revealInFinder(path: node.path)
                            } label: {
                                Label("Finder", systemImage: "folder")
                                    .frame(maxWidth: .infinity)
                            }

                            Button {
                                DiskCleanupService.openInTerminal(path: node.path)
                            } label: {
                                Label("Terminal", systemImage: "terminal")
                                    .frame(maxWidth: .infinity)
                            }
                        }

                        Button(role: .destructive) {
                            viewModel.deleteSingleNode(node, mode: .trash)
                        } label: {
                            Label("Move to Trash", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(assessment.isLockedByDefault || node.path == viewModel.scannedRootNode?.path)
                    }
                } else {
                    Text("Select a folder from the list or the map to see details.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var scanningPlaceholder: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("ncdu Disk Scan Running...")
                .font(.headline)
            Text(viewModel.explorerProgressText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("Cancel Scan") {
                viewModel.cancelExplorerScan()
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyExplorerState: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.magnifyingglass")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("ncdu Disk Explorer")
                .font(.title2.bold())
            Text("Pick a quick folder from the left menu, or scan any folder with ncdu. Then look at it in the tree list and in the Space Map.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 10) {
                Button {
                    viewModel.startExplorerScan(path: "\(NSHomeDirectory())/Library")
                } label: {
                    Label("Scan ~/Library", systemImage: "books.vertical.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    viewModel.startExplorerScan(path: NSHomeDirectory())
                } label: {
                    Label("Scan Home (~)", systemImage: "house.fill")
                }

                Button {
                    viewModel.chooseAndScanDirectory()
                } label: {
                    Label("Choose Folder...", systemImage: "folder.badge.plus")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var basketActionBar: some View {
        HStack(spacing: 14) {
            Image(systemName: "basket.fill")
                .foregroundStyle(Color.accentColor)
            Text("Cleanup Basket: \(viewModel.basketItems.count) items")
                .font(.subheadline.weight(.semibold))
            Text("(\(ByteFormatting.string(viewModel.basketTotalBytes)) to free)")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Empty Basket") {
                viewModel.clearBasket()
            }

            Button {
                viewModel.cleanBasket(mode: .trash)
            } label: {
                Label("Move to Trash", systemImage: "trash.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)

            Button(role: .destructive) {
                isConfirmingPermanentBasketDelete = true
            } label: {
                Label("Delete Permanently", systemImage: "xmark.bin.fill")
            }
        }
        .background(.ultraThinMaterial)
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

    var body: some View {
        let assessment = SafetyAdvisor.assess(path: node.path)
        let ratio = min(1.0, max(0.0, Double(node.effectiveSize) / Double(max(1, parentSize))))

        HStack(spacing: 10) {
            Button(action: onToggleBasket) {
                Image(systemName: assessment.isLockedByDefault ? "lock.fill" : (inBasket ? "checkmark.circle.fill" : "circle"))
                    .foregroundStyle(
                        assessment.isLockedByDefault
                            ? .red.opacity(0.75)
                            : (inBasket ? Color.accentColor : .secondary)
                    )
            }
            .buttonStyle(.plain)

            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                .foregroundStyle(assessment.level.tintColor)

            Text(node.name)
                .font(.system(size: 13, weight: isFocused ? .semibold : .regular))
                .lineLimit(1)

            if assessment.level != .neutral {
                SafetyBadgePill(level: assessment.level)
            }

            Spacer()

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.14))
                    Capsule()
                        .fill(assessment.level.tintColor.opacity(0.72))
                        .frame(width: max(3, geo.size.width * ratio))
                }
            }
            .frame(width: 90, height: 7)

            Text(ByteFormatting.string(node.effectiveSize))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .frame(width: 82, alignment: .trailing)

            if node.isDirectory {
                Button(action: onDrillDown) {
                    Image(systemName: "chevron.right.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open Folder")
            } else {
                Color.clear.frame(width: 16, height: 16)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isFocused ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if node.isDirectory {
                onDrillDown()
            } else {
                onToggleBasket()
            }
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            if node.isDirectory {
                Button("Open Folder", action: onDrillDown)
            }
            Button(inBasket ? "Remove from Basket" : "Add to Cleanup Basket", action: onToggleBasket)
                .disabled(assessment.isLockedByDefault)
            Button("Show in Finder", action: onReveal)
            Divider()
            Button("Move to Trash", role: .destructive, action: onTrash)
                .disabled(assessment.isLockedByDefault)
        }
    }
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isSelected ? color.opacity(0.22) : Color.secondary.opacity(0.1), in: Capsule())
                .foregroundStyle(isSelected ? color : .secondary)
        }
        .buttonStyle(.plain)
    }
}
