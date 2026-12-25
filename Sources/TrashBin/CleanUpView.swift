import SwiftUI
import TrashBinCore

struct CleanUpView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<CleanupKind> = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    section("Safe to clear", "These come back on their own when an app needs them.", safe: true)
                    section("Review first", "Probably clutter, but check before you clear it. Nothing here is selected for you.", safe: false)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Trash").font(.title2.bold())
                        HStack { TrashStatus(); Spacer(minLength: 0) }.card()
                    }
                }
                .padding(28)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            Divider()
            actionBar
        }
    }

    @ViewBuilder private func section(_ title: String, _ subtitle: String, safe: Bool) -> some View {
        let groups = model.groups.filter { $0.kind.isSafe == safe }
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold())
                Text(groups.isEmpty ? "Nothing to clear right now." : subtitle).foregroundStyle(.secondary)
            }
            if !groups.isEmpty {
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        GroupRow(group: group, isExpanded: Binding(
                            get: { expanded.contains(group.kind) },
                            set: { open in withAnimation(.snappy) { if open { expanded.insert(group.kind) } else { expanded.remove(group.kind) } } }
                        ))
                        if group.id != groups.last?.id { Divider().padding(.leading, 82) }
                    }
                }
                .card(padding: 6)
            }
        }
    }

    private var actionBar: some View {
        let items = model.selectedItems
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("Nothing selected").foregroundStyle(.secondary)
                } else {
                    Text(items.reduce(0) { $0 + $1.size }.bytes).font(.title3.bold()).contentTransition(.numericText())
                    Text(items.count == 1 ? "1 item selected" : "\(items.count.formatted()) items selected").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isWorking { ProgressView().controlSize(.small) }
            Button("Move to Trash…") { model.askToClean() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(items.isEmpty || model.isWorking)
        }
        .padding(.horizontal, 28)
        .frame(height: 56)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
    }
}

private struct GroupRow: View {
    @Environment(AppModel.self) private var model
    let group: CleanupGroup
    @Binding var isExpanded: Bool

    private var available: [CleanupItem] { group.items.filter { $0.inUseBy == nil } }
    private var locked: Int64 { group.size - available.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // With nothing available there is nothing to be "all selected".
                Toggle(sources: available.isEmpty ? [.constant(false)] : available.map(selected), isOn: \.self) { Text("Select \(group.kind.title)") }
                    .labelsHidden().toggleStyle(.checkbox).disabled(available.isEmpty)
                Button { isExpanded.toggle() } label: {
                    HStack(spacing: 12) {
                        IconTile(symbol: group.kind.symbol, color: group.kind.isSafe ? Category.caches.color : Category.developer.color, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.kind.title).font(.headline)
                            Text(group.kind.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(group.size.bytes).font(.headline)
                            if locked > 0 { Text("\(locked.bytes) in use").font(.caption).foregroundStyle(.secondary) }
                        }
                        .monospacedDigit().fixedSize()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Hides the items" : "Shows the items")
            }
            .padding(12)
            if isExpanded {
                VStack(spacing: 0) { ForEach(group.items, content: itemRow) }
                    .padding(.leading, 44).padding(.trailing, 12).padding(.bottom, 10)
            }
        }
    }

    private func itemRow(_ item: CleanupItem) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: selected(item)) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.displayName).lineLimit(1).truncationMode(.middle)
                    Text("~/" + item.relativePath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 4)
            }
            .toggleStyle(.checkbox)
            .disabled(item.inUseBy != nil)
            Spacer()
            if let app = item.inUseBy {
                Label("Quit \(app) first", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
            }
            Text(item.size.bytes).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        .padding(.vertical, 5)
    }

    private func selected(_ item: CleanupItem) -> Binding<Bool> {
        Binding(get: { model.selection.contains(item.id) }, set: { if $0 { model.selection.insert(item.id) } else { model.selection.remove(item.id) } })
    }
}
