import SwiftUI
import TrashBinCore

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    static let hidden = Color(light: 0xC7C7CC, dark: 0x5A5A5E)
}

extension TrashBinCore.Category {
    var title: String {
        switch self {
        case .apps: "Apps"
        case .developer: "Developer files"
        case .appData: "App data"
        case .documents: "Documents"
        case .media: "Photos, video and music"
        case .caches: "Caches and Trash"
        case .system: "macOS"
        }
    }

    var detail: String {
        switch self {
        case .apps: "Everything in Applications"
        case .developer: "Code tools, packages, simulators and AI models"
        case .appData: "What apps store in your Library"
        case .documents: "Your files, downloads and archives"
        case .media: "Pictures, footage, audio and photo libraries"
        case .caches: "Temporary files that can usually be cleared"
        case .system: "The system, its updates and working files"
        }
    }

    var symbol: String {
        switch self {
        case .apps: "app.badge.fill"
        case .developer: "hammer.fill"
        case .appData: "square.stack.3d.up.fill"
        case .documents: "doc.fill"
        case .media: "photo.fill"
        case .caches: "arrow.3.trianglepath"
        case .system: "gearshape.fill"
        }
    }

    /// Checked for colour-blind separation between neighbours in this order, in light and dark mode.
    var color: Color {
        switch self {
        case .apps: Color(light: 0x257DE0, dark: 0x338CED)
        case .developer: Color(light: 0xF47230, dark: 0xE76624)
        case .appData: Color(light: 0x00B894, dark: 0x00A888)
        case .documents: Color(light: 0xF2A600, dark: 0xD28E05)
        case .media: Color(light: 0xEE7FAC, dark: 0xE24D8B)
        case .caches: Color(light: 0x008A17, dark: 0x0AAC23)
        case .system: Color(light: 0x8E8E93, dark: 0x8E8E93)
        }
    }
}

extension CleanupKind {
    var title: String {
        switch self {
        case .appCaches: "App caches"
        case .browserCaches: "Browser caches"
        case .packageCaches: "Package manager caches"
        case .xcodeBuilds: "Xcode build files"
        case .logs: "Logs"
        case .toolDownloads: "Tool downloads"
        case .xcodeArchives: "Xcode archives and device files"
        case .installers: "Old installers"
        }
    }

    var why: String {
        switch self {
        case .appCaches: "Copies apps keep to load faster. They rebuild them, though music or video saved for offline use may need downloading again."
        case .browserCaches: "Saved bits of websites. Your history, passwords and tabs stay; pages load a little slower the first time."
        case .packageCaches: "Downloads kept by npm, Homebrew, pip, uv and similar tools. They fetch them again when needed."
        case .xcodeBuilds: "Intermediate build products. Xcode makes them again on the next build."
        case .logs: "Records apps write for troubleshooting. New ones start on their own."
        case .toolDownloads: "Models, browsers and data that command-line tools fetched. Some are large and slow to download again."
        case .xcodeArchives: "Archives let you resubmit or debug released apps. Device files come back when you reconnect the device."
        case .installers: "Disk images and packages in Downloads. Keep any you can't download again."
        }
    }

    var symbol: String {
        switch self {
        case .appCaches: "square.stack.3d.up.fill"
        case .browserCaches: "globe"
        case .packageCaches: "shippingbox.fill"
        case .xcodeBuilds: "hammer.fill"
        case .logs: "text.alignleft"
        case .toolDownloads: "terminal.fill"
        case .xcodeArchives: "archivebox.fill"
        case .installers: "opticaldiscdrive.fill"
        }
    }
}

/// The small coloured square System Settings uses beside each row.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay { Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium)).foregroundStyle(.white) }
            .accessibilityHidden(true)
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// What just happened, with the next step beside it.
struct NoticeView: View {
    @Environment(AppModel.self) private var model
    let notice: Notice
    @State private var showsFailures = false

    var body: some View {
        HStack(spacing: 14) {
            Text(notice.message).fixedSize(horizontal: false, vertical: true)
            if !notice.failures.isEmpty {
                Button("\(notice.failures.count) skipped") { showsFailures = true }
                    .popover(isPresented: $showsFailures) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(notice.failures, id: \.self) { Text($0).font(.callout).textSelection(.enabled) }
                            }
                            .padding()
                        }
                        .frame(width: 420).frame(maxHeight: 260)
                    }
            }
            if notice.offersEmptyTrash {
                if model.trash == nil {
                    Button("Open Trash in Finder") { model.openTrashInFinder() }
                } else {
                    Button("Empty Trash…") { model.askToEmptyTrash() }
                }
            }
            Button("Dismiss", systemImage: "xmark") { model.notice = nil }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .frame(maxWidth: 680)
    }
}

/// Lists the exact items and the total before anything moves.
struct ConfirmationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let confirmation: Confirmation

    private var isPermanent: Bool { confirmation.action == .emptyTrash }
    private var count: String { confirmation.items.count == 1 ? "1 item" : "\(confirmation.items.count.formatted()) items" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isPermanent ? "Permanently delete \(count)?" : "Move \(count) to the Trash?").font(.title2.bold())
                Text(isPermanent
                    ? "This empties your whole Trash, including anything you put there yourself. You can't undo it."
                    : "You can put them back from the Trash until you empty it. The space comes back once you do.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List(confirmation.items) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        if !isPermanent {
                            Text("~/" + item.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Text(item.size > 0 ? item.size.bytes : "Under 1 MB").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 260)
            HStack {
                Text("Total \(confirmation.size.bytes)").font(.headline)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isPermanent ? "Delete permanently" : "Move to Trash", role: isPermanent ? .destructive : nil) {
                    dismiss()
                    model.perform(confirmation)
                }
                .buttonStyle(.borderedProminent)
                .tint(isPermanent ? .red : nil)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 520)
    }
}
