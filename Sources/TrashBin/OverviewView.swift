import SwiftUI
import TrashBinCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: String?

    private struct Part: Identifiable {
        let id: String, detail: String, symbol: String, color: Color
        let size: Int64
        /// Growth since the scan being compared with.
        let change: Int64?
    }

    private var parts: [Part] {
        guard let now = model.summary else { return [] }
        let before = model.baseline
        return Category.allCases.map { category in
            Part(id: category.title, detail: category.detail, symbol: category.symbol, color: category.color, size: now[category], change: before.map { now[category] - $0[category] })
        } + [Part(
            id: "Snapshots and protected files",
            // Copied files share space but count in full, which can swallow this remainder.
            detail: now.hidden == 0 ? "Can't be measured, because copied files share space"
                : model.hasFullDiskAccess ? "Time Machine's recent copies and folders only macOS can open" : "Includes folders TrashBin needs Full Disk Access to measure",
            symbol: "lock.fill", color: .hidden, size: now.hidden, change: before.map { now.hidden - $0.hidden }
        )]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !model.hasFullDiskAccess { accessCard }
                header
                StorageBar(segments: parts.map { .init(id: $0.id, size: $0.size, color: $0.color) }, total: model.space.total, hovered: $hovered)
                HStack(alignment: .top, spacing: 18) {
                    categoryList
                    VStack(spacing: 18) {
                        safeCard
                        trashCard
                    }
                    .frame(width: 264)
                }
                biggest
            }
            .padding(28)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
    }

    private var accessCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.title2).foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Some folders are missing from this scan").font(.headline)
                Text("With Full Disk Access, TrashBin can measure them and empty the Trash.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Turn on access") { model.setUpAccess() }.buttonStyle(.borderedProminent).disabled(model.isWorking)
        }
        .card()
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.space.free.bytes) free").font(.system(size: 48, weight: .bold))
                Text("\(model.space.used.bytes) of \(model.space.total.bytes) used")
                    .font(.title3).foregroundStyle(.secondary)
                    + Text(model.space.purgeable > 1_000_000_000 ? ". macOS can free another \(model.space.purgeable.bytes) by itself." : "")
                    .font(.title3).foregroundStyle(.secondary)
            }
            Spacer()
            if let before = model.baseline {
                let growth = before.free - model.space.free
                VStack(alignment: .trailing, spacing: 2) {
                    Label(abs(growth) < 50_000_000 ? "No change" : "\(abs(growth).bytes) \(growth > 0 ? "more used" : "freed")",
                          systemImage: abs(growth) < 50_000_000 ? "equal" : growth > 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.headline)
                    Text("compared with \(before.date.formatted(.relative(presentation: .named)))").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var categoryList: some View {
        VStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                HStack(spacing: 12) {
                    IconTile(symbol: part.symbol, color: part.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(part.id)
                        Text(part.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let change = part.change, abs(change) >= 50_000_000 {
                        Text((change > 0 ? "+" : "−") + abs(change).bytes).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            .help("Change since the scan \(model.baseline!.date.formatted(.relative(presentation: .named)))")
                    }
                    Text(part.size > 0 ? part.size.bytes : "Unknown").monospacedDigit().frame(width: 76, alignment: .trailing)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(hovered == part.id ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
                .onHover { hovered = $0 ? part.id : (hovered == part.id ? nil : hovered) }
                .accessibilityElement(children: .combine)
                if index < parts.count - 1 { Divider().padding(.leading, 54) }
            }
        }
        .card(padding: 4)
    }

    private var safeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Safe to clear", systemImage: "checkmark.shield.fill").font(.headline)
            Text(model.safeSize > 0 ? model.safeSize.bytes : "All clear").font(.system(size: 30, weight: .bold))
            Text(model.safeSize > 0 ? "Caches, logs and build files that come back on their own." : "No caches, logs or build files worth clearing right now.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.safeSize > 0 {
                Button { model.screen = .cleanUp } label: { Text("Review and clean").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .card()
    }

    private var trashCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Trash", systemImage: "trash.fill").font(.headline)
            TrashStatus()
        }
        .card()
    }

    private var biggest: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Biggest folders").font(.title2.bold())
            let nodes = model.root?.biggestItems(8) ?? []
            VStack(spacing: 2) {
                ForEach(nodes) { node in FolderRow(node: node, largest: nodes.first?.size ?? 1) { model.explore(node) } }
            }
            .card(padding: 8)
        }
    }
}

/// The Trash's size and the button that fits what macOS allows.
struct TrashStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let trash = model.trash {
            let size = trash.reduce(0) { $0 + $1.size }
            Text(trash.isEmpty ? "The Trash is empty." : "\(trash.count.formatted()) \(trash.count == 1 ? "item" : "items"), \(size > 0 ? size.bytes : "under 1 MB")")
                .foregroundStyle(.secondary)
            if !trash.isEmpty { Button("Empty Trash…") { model.askToEmptyTrash() }.disabled(model.isWorking) }
        } else {
            Text("macOS won't show TrashBin what's inside without Full Disk Access.").font(.callout).foregroundStyle(.secondary)
            Button("Open Trash in Finder") { model.openTrashInFinder() }
        }
    }
}

struct StorageBar: View {
    struct Segment: Identifiable { let id: String; let size: Int64; let color: Color }
    let segments: [Segment]
    let total: Int64
    @Binding var hovered: String?

    var body: some View {
        GeometryReader { proxy in
            let visible = segments.filter { Double($0.size) / Double(max(total, 1)) * proxy.size.width >= 2 }
            HStack(spacing: 2) {
                ForEach(visible) { segment in
                    Rectangle().fill(segment.color)
                        .opacity(hovered == nil || hovered == segment.id ? 1 : 0.35)
                        .frame(width: max(2, Double(segment.size) / Double(max(total, 1)) * proxy.size.width - 2))
                        .onHover { hovered = $0 ? segment.id : (hovered == segment.id ? nil : hovered) }
                        .help("\(segment.id): \(segment.size.bytes)")
                        .accessibilityLabel(segment.id).accessibilityValue(segment.size.bytes)
                }
                Rectangle().fill(.quaternary).accessibilityHidden(true)
            }
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
        }
        .frame(height: 26)
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}

/// A ranked row: icon, name, length against the largest, size.
struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let largest: Int64
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(nsImage: model.icon(node)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Text(model.displayPath(node)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .frame(width: 240, alignment: .leading)
                GeometryReader { proxy in
                    UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                        .fill(node.category.color)
                        .frame(width: max(3, proxy.size.width * Double(node.size) / Double(max(largest, 1))))
                }
                .frame(height: 12)
                Text(node.size.bytes).monospacedDigit().frame(width: 76, alignment: .trailing)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Show in Explore. Mostly \(node.category.title.lowercased()).")
        .contextMenu { NodeMenu(node: node) }
    }
}

struct NodeMenu: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        if node.canOpen { Button("Open in Explore") { model.explore(node) } }
        Button("Show in Finder") { model.reveal(node) }
        if model.mayTrash(node) {
            Divider()
            Button("Move to Trash…") { model.askToTrash([node]) }.disabled(model.isWorking)
        }
    }
}
