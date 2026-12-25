import Foundation

public enum Category: Int, CaseIterable, Codable, Sendable, Identifiable {
    case apps, developer, appData, documents, media, caches, system
    public var id: Int { rawValue }
}

/// Decides which category a folder or file belongs to.
enum Classifier {
    /// Folders whose whole contents share one category. `~` stands for any user's home.
    /// `nil` means "decide file by file, from the extension".
    private static let rules: [String: Category?] = [
        "Users": nil,
        "Applications": .apps,
        "Library/Caches": .caches,
        "Library/Developer": .developer,
        "Library/Application Support": .appData,
        "opt": .developer,
        "usr/local": .developer,
        "~": nil,
        "~/Applications": .apps,
        "~/Movies": .media,
        "~/Music": .media,
        "~/Pictures": .media,
        "~/.Trash": .caches,
        "~/.cache": .caches,
        "~/Library": .appData,
        "~/Library/Caches": .caches,
        "~/Library/Logs": .caches,
        "~/Library/Developer": .developer,
        "~/Library/Android": .developer,
        "~/Library/Containers/com.docker.docker": .developer,
        "~/Library/Mobile Documents": nil,
        "~/Library/CloudStorage": nil,
    ]

    private static let developerFolders: Set<String> = [
        "node_modules", ".git", ".venv", "venv", "DerivedData", "Pods", ".gradle", "__pycache__", ".build", ".next",
    ]

    static func folder(name: String, relativePath: String, inherited: Category?) -> Category? {
        var key = relativePath
        if relativePath.hasPrefix("Users/") {
            let parts = relativePath.split(separator: "/", maxSplits: 2)
            key = parts.count == 3 ? "~/\(parts[2])" : "~"
            if parts.count == 3, rules[key] == nil, parts[2].hasPrefix("."), !parts[2].contains("/") {
                return .developer // hidden folders in a home are almost all command-line tools
            }
        }
        if let rule = rules[key] { return rule }
        if inherited == nil {
            if name.hasSuffix(".app") { return .apps }
            if mediaPackages.contains((name as NSString).pathExtension) { return .media }
            if developerFolders.contains(name) { return .developer }
        }
        return inherited
    }

    static func isPackage(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && (packages.contains(ext) || mediaPackages.contains(ext))
    }

    static func isLibraryPackage(_ name: String) -> Bool {
        mediaPackages.contains((name as NSString).pathExtension.lowercased())
    }

    private static let packages: Set<String> = [
        "app", "bundle", "framework", "xcarchive", "sparsebundle", "pkg", "plugin", "kext", "rtfd", "pages", "numbers", "key", "vmwarevm", "pvm", "utm",
    ]
    private static let mediaPackages: Set<String> = [
        "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band", "aplibrary",
    ]

    /// Extensions packed into an integer so millions of files can be checked without making strings.
    private static let mediaExtensions = Set([
        "jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp", "raw", "dng", "cr2", "cr3", "nef", "arw", "psd", "svg",
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mpg", "mpeg", "mts", "braw", "r3d", "prproj",
        "mp3", "m4a", "wav", "aif", "aiff", "flac", "aac", "ogg", "caf", "m4p", "m4b",
    ].map { ext in ext.utf8.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } })

    static func file(name: UnsafePointer<CChar>) -> Category {
        guard let dot = strrchr(name, 0x2E) else { return .documents }
        var key: UInt64 = 0
        var p = UnsafePointer(dot) + 1
        for _ in 0..<8 where p.pointee != 0 {
            key = key << 8 | UInt64(UInt8(truncatingIfNeeded: tolower(Int32(p.pointee))))
            p += 1
        }
        return p.pointee == 0 && mediaExtensions.contains(key) ? .media : .documents
    }
}
