import SwiftUI
import TrashBinCore

struct ExploreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Node?
    @State private var zoomAnchor = UnitPoint.center

    var body: some View {
        if let folder = model.folder {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Breadcrumbs(folder: folder, open: open)
                    ZStack {
                        Treemap(folder: folder, hovered: $hovered) { node, anchor in
                            zoomAnchor = anchor
                            open(node)
                        }
                        .id(folder.id)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.86, anchor: zoomAnchor).combined(with: .opacity))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    caption(folder)
                }
                .padding(20)
                Divider()
                ranking(folder).frame(width: 290)
            }
        }
    }

    private func open(_ node: Node) {
        guard node.canOpen else { return }
        hovered = nil
        withAnimation(.snappy(duration: 0.28)) { model.folder = node }
    }

    /// Always one line tall, so hovering never shifts the map.
    private func caption(_ folder: Node) -> some View {
        let node = hovered ?? folder
        let share = Double(node.size) / Double(max(folder.size, 1))
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(node.category.color).frame(width: 12, height: 12)
            Text(node === folder ? "Mostly \(node.category.title.lowercased())" : node.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Text(node === folder
                ? "\(node.size.bytes) in \(node.fileCount.formatted()) files. \(folder.children.contains(where: \.canOpen) ? "Click a block to open it." : "Right-click a block to show it in Finder.")"
                : "\(node.size.bytes), \(share.formatted(.percent.precision(.fractionLength(0...1)))) of this folder, \(node.category.title.lowercased())")
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    private func ranking(_ folder: Node) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(folder.children) { node in
                    Button { open(node) } label: { rankedRow(node, in: folder) }
                        .buttonStyle(.plain)
                        .contextMenu { NodeMenu(node: node) }
                }
                if folder.smallItemsSize > 0 {
                    HStack {
                        Text("Items under 1 MB").foregroundStyle(.secondary)
                        Spacer()
                        Text(folder.smallItemsSize.bytes).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
            }
            .padding(10)
        }
    }

    private func rankedRow(_ node: Node, in folder: Node) -> some View {
        let isHovered = hovered === node || hovered?.parent === node
        return HStack(spacing: 8) {
            Image(nsImage: model.icon(node)).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(node.size.bytes).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                GeometryReader { proxy in
                    Capsule().fill(.quaternary).overlay(alignment: .leading) {
                        Capsule().fill(node.category.color).frame(width: max(3, proxy.size.width * Double(node.size) / Double(max(folder.size, 1))))
                    }
                }
                .frame(height: 4)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).opacity(node.canOpen ? 1 : 0)
        }
        .padding(8)
        .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovered = $0 ? node : (hovered === node ? nil : hovered) }
    }
}

private struct Breadcrumbs: View {
    let folder: Node
    let open: (Node) -> Void

    var body: some View {
        HStack(spacing: 4) {
            let path = folder.ancestors
            ForEach(path) { node in
                if node !== path.first { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary) }
                Button(node.parent == nil ? "Macintosh HD" : node.name) { open(node) }
                    .buttonStyle(.plain)
                    .fontWeight(node === folder ? .semibold : .regular)
                    .foregroundStyle(node === folder ? .primary : .secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .layoutPriority(node === folder ? 1 : 0)
            }
            Spacer(minLength: 12)
            Text(folder.size.bytes).fontWeight(.semibold).monospacedDigit().fixedSize()
        }
        .font(.title3)
    }
}

/// Blocks sized by bytes, two levels deep, so a folder shows what it is made of before you open it.
struct Treemap: View {
    let folder: Node
    @Binding var hovered: Node?
    let open: (Node, UnitPoint) -> Void

    private struct Tile: Identifiable {
        let id: String
        let node: Node? // nil for the block of small leftovers
        let rect: CGRect
        let size: Int64
        let isGroup: Bool
        let isNested: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(tiles(in: proxy.size)) { tile in
                    TileView(node: tile.node, size: tile.size, isGroup: tile.isGroup, isNested: tile.isNested, isHovered: tile.node != nil && hovered === tile.node)
                        .frame(width: tile.rect.width, height: tile.rect.height)
                        .contentShape(.rect)
                        .onHover { inside in
                            guard let node = tile.node else { return }
                            hovered = inside ? node : (hovered === node ? node.parent === folder ? nil : node.parent : hovered)
                        }
                        .onTapGesture { activate(tile, in: proxy.size) }
                        .contextMenu { if let node = tile.node { NodeMenu(node: node) } }
                        .accessibilityElement()
                        .accessibilityLabel(tile.node?.name ?? "Smaller items")
                        .accessibilityValue(tile.size.bytes)
                        .accessibilityAddTraits(tile.node?.canOpen == true ? .isButton : [])
                        .accessibilityAction { activate(tile, in: proxy.size) }
                        .offset(x: tile.rect.minX, y: tile.rect.minY)
                }
            }
        }
    }

    /// Opens a folder. A nested file opens the folder around it.
    private func activate(_ tile: Tile, in size: CGSize) {
        guard let node = tile.node, let target = node.canOpen ? node : node.parent, target !== folder else { return }
        open(target, UnitPoint(x: tile.rect.midX / size.width, y: tile.rect.midY / size.height))
    }

    private func tiles(in size: CGSize) -> [Tile] {
        blocks(of: folder, in: CGRect(origin: .zero, size: size), nested: false).flatMap { tile -> [Tile] in
            guard let node = tile.node, node.canOpen, tile.rect.width > 96, tile.rect.height > 72 else { return [tile] }
            let inner = CGRect(x: tile.rect.minX + 5, y: tile.rect.minY + 25, width: tile.rect.width - 10, height: tile.rect.height - 30)
            return [Tile(id: tile.id, node: node, rect: tile.rect, size: tile.size, isGroup: true, isNested: false)] + blocks(of: node, in: inner, nested: true)
        }
    }

    private func blocks(of folder: Node, in rect: CGRect, nested: Bool) -> [Tile] {
        guard folder.size > 0, rect.width > 8, rect.height > 8 else { return [] }
        // Anything that would be a sliver joins one block of leftovers.
        let bytesPerPoint = Double(folder.size) / (rect.width * rect.height)
        let shown = folder.children.prefix { Double($0.size) / bytesPerPoint >= (nested ? 160 : 400) }
        let leftover = folder.size - shown.reduce(0) { $0 + $1.size }
        var items: [(node: Node?, size: Int64)] = shown.map { ($0, $0.size) }
        if Double(leftover) / bytesPerPoint >= 60 { items.append((nil, leftover)) }
        return zip(items, squarify(items.map { Double($0.size) }, in: rect)).map { item, rect in
            Tile(id: item.node.map { "\($0.id)" } ?? "rest of \(folder.id)", node: item.node, rect: rect.insetBy(dx: 1, dy: 1), size: item.size, isGroup: false, isNested: nested)
        }
    }
}

/// Splits a rectangle in proportion to `values` (largest first), keeping blocks close to square.
func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
    let total = values.reduce(0, +)
    guard total > 0 else { return values.map { _ in .zero } }
    let scale = rect.width * rect.height / total
    var free = rect, result: [CGRect] = [], index = 0

    while index < values.count {
        let side = min(free.width, free.height)
        guard side > 0 else { return result + values[index...].map { _ in CGRect(origin: free.origin, size: .zero) } }
        func worst(_ areas: ArraySlice<Double>) -> Double {
            let sum = areas.reduce(0, +) * scale
            return areas.reduce(0) { max($0, max(side * side * $1 * scale / (sum * sum), sum * sum / (side * side * $1 * scale))) }
        }
        var end = index + 1
        while end < values.count, worst(values[index...end]) <= worst(values[index..<end]) { end += 1 }

        let depth = values[index..<end].reduce(0, +) * scale / side
        var offset = 0.0
        for value in values[index..<end] {
            let length = value * scale / depth
            result.append(free.width >= free.height
                ? CGRect(x: free.minX, y: free.minY + offset, width: depth, height: length)
                : CGRect(x: free.minX + offset, y: free.minY, width: length, height: depth))
            offset += length
        }
        free = free.width >= free.height
            ? CGRect(x: free.minX + depth, y: free.minY, width: max(0, free.width - depth), height: free.height)
            : CGRect(x: free.minX, y: free.minY + depth, width: free.width, height: max(0, free.height - depth))
        index = end
    }
    return result
}

private struct TileView: View {
    let node: Node?
    let size: Int64
    let isGroup: Bool, isNested: Bool, isHovered: Bool

    var body: some View {
        let color = node?.category.color ?? .hidden
        RoundedRectangle(cornerRadius: isNested ? 5 : 9, style: .continuous)
            .fill(color.opacity(isGroup ? (isHovered ? 0.30 : 0.18) : (isHovered ? 0.72 : 0.46)))
            .overlay(alignment: .topLeading) {
                if isGroup {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text(name).fontWeight(.semibold).fixedSize()
                            Spacer(minLength: 0)
                            Text(size.bytes).foregroundStyle(.secondary).fixedSize()
                        }
                        Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.caption).padding(.horizontal, 9).padding(.top, 6)
                } else {
                    label
                }
            }
    }

    private var name: String { node?.name ?? "Smaller items" }

    /// Leaves the label out when the block is too small to read it.
    private var label: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 52, proxy.size.height >= 22 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.medium).truncationMode(.middle)
                    if proxy.size.height >= 40 { Text(size.bytes).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .font(isNested ? .caption : .callout)
                .padding(.horizontal, 7).padding(.vertical, 5)
            }
        }
    }
}
