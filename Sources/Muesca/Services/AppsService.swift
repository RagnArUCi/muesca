import Foundation
import AppKit
import Combine

/// Lanzador de apps: favoritas fijadas + búsqueda en las carpetas de aplicaciones.
final class AppsService: ObservableObject {
    static let shared = AppsService()

    struct AppEntry: Identifiable, Hashable { var id: String { path }; let path: String; let name: String }

    @Published private(set) var all: [AppEntry] = []
    @Published var favorites: [String] { didSet { Store.save(favorites, to: "favoriteApps") } }
    @Published var bookmarks: [String] { didSet { Store.save(bookmarks, to: "bookmarks") } }

    private var iconCache: [String: NSImage] = [:]

    init() {
        favorites = Store.load([String].self, from: "favoriteApps") ?? [
            "/System/Applications/Calendar.app", "/System/Applications/Notes.app",
            "/System/Applications/System Settings.app", "/System/Library/CoreServices/Finder.app",
        ].filter { FileManager.default.fileExists(atPath: $0) }
        bookmarks = Store.load([String].self, from: "bookmarks") ?? ["https://www.youtube.com", "https://www.google.com/maps"]
    }

    func scan() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        NSHomeDirectory() + "/Applications"]
            var found: [AppEntry] = []
            for d in dirs {
                guard let items = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
                for i in items where i.hasSuffix(".app") {
                    found.append(AppEntry(path: d + "/" + i, name: String(i.dropLast(4))))
                }
                // un nivel más (p. ej. /Applications/Utilities, carpetas de suites)
                for i in items where !i.hasSuffix(".app") {
                    let sub = d + "/" + i
                    if let inner = try? FileManager.default.contentsOfDirectory(atPath: sub) {
                        for j in inner where j.hasSuffix(".app") { found.append(AppEntry(path: sub + "/" + j, name: String(j.dropLast(4)))) }
                    }
                }
            }
            let unique = Dictionary(found.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }).values
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async { self?.all = unique }
        }
    }

    func icon(_ path: String) -> NSImage {
        if let i = iconCache[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 64, height: 64)
        iconCache[path] = i
        return i
    }

    func name(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    func launch(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    func toggleFavorite(_ path: String) {
        if let i = favorites.firstIndex(of: path) { favorites.remove(at: i) } else { favorites.append(path) }
    }
}
