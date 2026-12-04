import SwiftUI

struct TreemapRect: Identifiable {
    let node: DiskNode
    let frame: CGRect
    var id: String { node.id }
}

struct TreemapView: View {
    let nodes: [DiskNode]
    let focusedNode: DiskNode?
    let isInBasket: (DiskNode) -> Bool
    let isActionLocked: (DiskNode) -> Bool
    let onSelect: (DiskNode) -> Void
    let onDrillDown: (DiskNode) -> Void
    let onToggleBasket: (DiskNode) -> Void
    let onRevealInFinder: (DiskNode) -> Void
    let onMoveToTrash: (DiskNode) -> Void

    @State private var hoveredID: String?

    var body: some View {
        let visibleNodes = Array(nodes.filter { $0.effectiveSize > 0 }.prefix(32))

        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let rects = Self.computeLayout(nodes: visibleNodes, in: bounds)

            if rects.isEmpty {
                ContentUnavailableView(
                    "Nothing to Show",
                    systemImage: "square.grid.3x1.folder.badge.plus",
                    description: Text("This folder has no size data to show.")
                )
            } else {
                ZStack(alignment: .topLeading) {
                    ForEach(rects) { item in
                        TreemapTileView(
                            node: item.node,
                            size: item.frame.size,
                            isFocused: focusedNode?.id == item.node.id,
                            isHovered: hoveredID == item.node.id,
                            inBasket: isInBasket(item.node),
                            onSelect: { onSelect(item.node) },
                            onDrillDown: { onDrillDown(item.node) },
                            onToggleBasket: { onToggleBasket(item.node) }
                        )
                        .frame(width: max(2, item.frame.width - 3), height: max(2, item.frame.height - 3))
                        .position(x: item.frame.midX, y: item.frame.midY)
                        .onHover { hovering in
                            hoveredID = hovering ? item.node.id : (hoveredID == item.node.id ? nil : hoveredID)
                        }
                        .contextMenu {
                            if item.node.isDirectory {
                                Button {
                                    onDrillDown(item.node)
                                } label: {
                                    Label("Open Folder", systemImage: "arrow.down.right.circle")
                                }
                            }
                            Button {
                                onToggleBasket(item.node)
                            } label: {
                                Label(
                                    isInBasket(item.node) ? "Remove from Selection" : "Add to Selection",
                                    systemImage: isInBasket(item.node) ? "minus.circle" : "plus.circle"
                                )
                            }
                            .disabled(isActionLocked(item.node))
                            Button {
                                onRevealInFinder(item.node)
                            } label: {
                                Label("Show in Finder", systemImage: "folder")
                            }
                            Divider()
                            Button(role: .destructive) {
                                onMoveToTrash(item.node)
                            } label: {
                                Label("Move to Trash", systemImage: "trash")
                            }
                            .disabled(isActionLocked(item.node))
                        }
                    }
                }
            }
        }
    }

    static func computeLayout(nodes: [DiskNode], in rect: CGRect) -> [TreemapRect] {
        guard !nodes.isEmpty, rect.width > 4, rect.height > 4 else { return [] }
        return sliceLayout(nodes: nodes, in: rect)
    }

    private static func sliceLayout(nodes: [DiskNode], in rect: CGRect) -> [TreemapRect] {
        guard !nodes.isEmpty else { return [] }
        if nodes.count == 1 {
            return [TreemapRect(node: nodes[0], frame: rect)]
        }

        let total = nodes.reduce(0.0) { $0 + Double(max(1, $1.effectiveSize)) }
        guard total > 0 else { return [] }

        var running = 0.0
        var splitIndex = 0
        let half = total / 2.0

        for idx in 0..<nodes.count {
            running += Double(max(1, nodes[idx].effectiveSize))
            if running >= half {
                splitIndex = max(1, idx + 1)
                break
            }
        }
        if splitIndex >= nodes.count {
            splitIndex = nodes.count - 1
        }

        let leftNodes = Array(nodes[0..<splitIndex])
        let rightNodes = Array(nodes[splitIndex..<nodes.count])
        let leftWeight = leftNodes.reduce(0.0) { $0 + Double(max(1, $1.effectiveSize)) }
        let ratio = CGFloat(min(0.92, max(0.08, leftWeight / total)))

        let firstRect: CGRect
        let secondRect: CGRect

        if rect.width >= rect.height {
            let w1 = rect.width * ratio
            firstRect = CGRect(x: rect.minX, y: rect.minY, width: w1, height: rect.height)
            secondRect = CGRect(x: rect.minX + w1, y: rect.minY, width: rect.width - w1, height: rect.height)
        } else {
            let h1 = rect.height * ratio
            firstRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h1)
            secondRect = CGRect(x: rect.minX, y: rect.minY + h1, width: rect.width, height: rect.height - h1)
        }

        return sliceLayout(nodes: leftNodes, in: firstRect) + sliceLayout(nodes: rightNodes, in: secondRect)
    }
}

private struct TreemapTileView: View {
    let node: DiskNode
    let size: CGSize
    let isFocused: Bool
    let isHovered: Bool
    let inBasket: Bool
    let onSelect: () -> Void
    let onDrillDown: () -> Void
    let onToggleBasket: () -> Void

    var body: some View {
        let assessment = SafetyAdvisor.assess(path: node.path)
        let baseColor = assessment.level.tintColor

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            baseColor.opacity(isHovered ? 0.42 : 0.28),
                            baseColor.opacity(isHovered ? 0.24 : 0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            inBasket ? Color.accentColor : (isFocused ? Color.primary.opacity(0.75) : baseColor.opacity(0.55)),
                            lineWidth: (inBasket || isFocused) ? 2 : 1
                        )
                )

            if size.width > 56 && size.height > 34 {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.caption2)
                            .foregroundStyle(baseColor)
                        Text(node.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if inBasket {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                        } else if assessment.level == .protected {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }
                    }

                    if size.height > 50 {
                        Text(ByteFormatting.string(node.effectiveSize))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if size.height > 72 && size.width > 95 && assessment.level != .neutral {
                        Text(assessment.level.title)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(baseColor.opacity(0.22), in: Capsule())
                            .foregroundStyle(baseColor)
                    }
                }
                .padding(6)
            }
        }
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
        .help("\(node.name) — \(ByteFormatting.string(node.effectiveSize))\n[\(assessment.level.title)] \(assessment.explanation)")
    }
}
