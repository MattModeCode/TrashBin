import SwiftUI
import TrashBinCore

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<LargeFile.ID> = []
    @State private var order = [KeyPathComparator(\LargeFile.size, order: .reverse)]
    @State private var search = ""

    private var files: [LargeFile] {
        (search.isEmpty ? model.largeFiles : model.largeFiles.filter { $0.name.localizedStandardContains(search) || $0.folder.localizedStandardContains(search) })
            .sorted(using: order)
    }

    private func nodes(_ ids: Set<LargeFile.ID>) -> [Node] { model.largeFiles.filter { ids.contains($0.id) }.map(\.node) }

    var body: some View {
        Table(files, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name) { file in
                HStack(spacing: 8) {
                    Image(nsImage: model.icon(file.node)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Text(model.displayPath(file.node.parent ?? file.node)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.vertical, 3)
            }
            TableColumn("Last opened", value: \.openedOrder) { file in
                Text(file.lastOpened?.formatted(date: .abbreviated, time: .omitted) ?? "No record").foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 120, max: 160)
            TableColumn("Size", value: \.size) { file in
                Text(file.size.bytes).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 80, ideal: 90, max: 120)
        }
        .contextMenu(forSelectionType: LargeFile.ID.self) { ids in
            let chosen = nodes(ids)
            if let node = chosen.first, chosen.count == 1 { NodeMenu(node: node) }
            else if chosen.contains(where: model.mayTrash) { Button("Move to Trash…") { model.askToTrash(chosen) } }
        } primaryAction: { ids in
            if let node = nodes(ids).first { model.reveal(node) }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "No files over 100 MB" : "No matches for “\(search)”", systemImage: "doc.text.magnifyingglass",
                    description: Text(search.isEmpty ? "Your space is in smaller files. Explore shows which folders add up." : "Try part of a file or folder name.")
                )
            }
        }
        .searchable(text: $search, prompt: "Name or folder")
        .navigationSubtitle("Over 100 MB")
        .toolbar {
            ToolbarItemGroup {
                let chosen = nodes(selection)
                Button("Show in Finder", systemImage: "folder") { chosen.first.map(model.reveal) }
                    .disabled(chosen.count != 1).help("Show the selected file in Finder")
                Button("Move to Trash…", systemImage: "trash") { model.askToTrash(chosen) }
                    .disabled(!chosen.contains(where: model.mayTrash) || model.isWorking)
                    .help("Only your own files can be moved. App and system files are left alone.")
            }
        }
    }
}
