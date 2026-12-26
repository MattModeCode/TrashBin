import SwiftUI

@main
struct TrashBinApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("TrashBin", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Disk") {
                Button("Scan again") { model.scan() }
                    .keyboardShortcut("r")
                    .disabled(model.phase != .ready)
                Button("Enclosing folder") { model.openEnclosingFolder() }
                    .keyboardShortcut(.upArrow)
                    .disabled(model.screen != .explore || model.folder?.parent == nil)
                Divider()
                ForEach(Array(Screen.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.title) { model.screen = screen }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
        }
    }
}

enum Screen: CaseIterable, Identifiable {
    case overview, explore, cleanUp, largeFiles
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .explore: "Explore"
        case .cleanUp: "Clean up"
        case .largeFiles: "Large files"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .explore: "square.grid.3x3.square"
        case .cleanUp: "sparkles"
        case .largeFiles: "doc.text.magnifyingglass"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Screen.allCases, selection: Binding(get: { model.screen }, set: { model.screen = $0 ?? model.screen })) { screen in
                Label(screen.title, systemImage: screen.symbol)
                    .badge(screen == .cleanUp && model.phase == .ready && model.safeSize > 0 ? Text(model.safeSize.bytes) : nil)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
            .safeAreaInset(edge: .bottom) { DiskMeter(space: model.space).padding(14) }
        } detail: {
            Group {
                switch model.phase {
                case .welcome: WelcomeView()
                case .scanning: ScanningView()
                case .ready:
                    switch model.screen {
                    case .overview: OverviewView()
                    case .explore: ExploreView()
                    case .cleanUp: CleanUpView()
                    case .largeFiles: LargeFilesView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.phase == .ready ? model.screen.title : "TrashBin")
            .toolbar {
                if model.phase == .ready {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Scan again", systemImage: "arrow.clockwise") { model.scan() }
                            .help("Measure the disk again (⌘R)")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = model.notice { NoticeView(notice: notice).padding(.horizontal, 20).padding(.bottom, model.screen == .cleanUp ? 72 : 20).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .animation(.snappy, value: model.notice)
        }
        .sheet(item: $model.confirmation) { ConfirmationSheet(confirmation: $0) }
        .onAppear { model.start() }
    }
}

/// Free space at a glance, always visible at the foot of the sidebar.
private struct DiskMeter: View {
    let space: DiskSpaceInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Macintosh HD", systemImage: "internaldrive.fill")
                .font(.callout.weight(.medium))
            GeometryReader { proxy in
                Capsule().fill(.quaternary)
                    .overlay(alignment: .leading) {
                        Capsule().fill(space.isLow ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                            .frame(width: proxy.size.width * space.usedShare)
                    }
            }
            .frame(height: 6)
            Label("\(space.free.bytes) free", systemImage: space.isLow ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .labelStyle(LowSpaceLabel(isLow: space.isLow))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LowSpaceLabel: LabelStyle {
    let isLow: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            if isLow { configuration.icon.foregroundStyle(.orange) }
            configuration.title
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var hasAccess = false
    @State private var isWaiting = false

    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            VStack(spacing: 8) {
                Text("See what's filling your Mac").font(.largeTitle.bold())
                Text(hasAccess
                    ? "Full Disk Access is on, so TrashBin can measure everything. Nothing is removed until you say so."
                    : "macOS keeps some folders private until you flip one switch. Nothing leaves this Mac, and nothing is removed until you say so.")
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if hasAccess {
                Button("Scan this Mac") { model.scan() }
                    .buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                accessSetup
            }
        }
        .frame(maxWidth: 520)
        .padding(40)
        .task {
            hasAccess = model.hasFullDiskAccess
            while !hasAccess {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if model.hasFullDiskAccess {
                    NSApp.activate()
                    return model.scan()
                }
            }
        }
    }

    @ViewBuilder private var accessSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            step(1, "Click Turn on Full Disk Access. The right list opens for you.")
            step(2, "Switch on TrashBin. If macOS offers Quit & Reopen, choose it.")
            step(3, "That's it. The scan starts by itself.")
        }
        HStack(spacing: 12) {
            Button(model.root == nil ? "Scan without it" : "Not now") { model.continueWithoutAccess() }
                .help("Some sizes will be missing, and TrashBin can't empty the Trash.")
            Button("Turn on Full Disk Access") {
                model.openPrivacySettings()
                isWaiting = true
            }
            .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
        if isWaiting {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the TrashBin switch").font(.headline)
                    Spacer()
                    Button("Reopen TrashBin") { model.relaunch() }
                }
                // One line each: a wrapping text with fixedSize makes the split view drop its sidebar.
                Group {
                    Text("Not in the list? Click + and choose TrashBin in Applications.")
                    Text("Already on? Reopen TrashBin.")
                    Text("Still waiting? Select TrashBin in the list, click −, then reopen TrashBin.")
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle.fill").foregroundStyle(.tint) }.font(.body)
    }
}

struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Measuring your disk").font(.largeTitle.bold())
            ProgressView(value: model.progressShare).progressViewStyle(.linear).controlSize(.large)
            HStack {
                Text("\(model.progress.bytes.bytes) in \(model.progress.files.formatted()) files").monospacedDigit().contentTransition(.numericText())
                Spacer()
                Button("Stop") { model.stopScan() }.keyboardShortcut(.cancelAction)
            }
            Text("/" + model.progress.path)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: 480)
        .padding(40)
    }
}
