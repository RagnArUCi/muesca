import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var added = Date()
    /// true si el archivo lo creó Muesca (texto o imagen soltados): se borra al quitarlo.
    var owned = false
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

/// La "bandeja": arrastras archivos al notch, quedan ahí, y luego los sacas
/// arrastrando a donde quieras (Finder, Mail, WhatsApp…). Guarda referencias,
/// no copias: no duplica gigas en disco.
final class ShelfService: ObservableObject {
    static let shared = ShelfService()
    @Published private(set) var items: [ShelfItem] = []

    let ownedDir: URL = {
        let d = Store.directory.appendingPathComponent("bandeja", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() {
        items = (Store.load([ShelfItem].self, from: "shelf") ?? []).filter(\.exists)
    }

    private func persist() { Store.save(items, to: "shelf") }

    func add(urls: [URL]) {
        var added = false
        for u in urls where !items.contains(where: { $0.path == u.path }) {
            items.insert(ShelfItem(path: u.path), at: 0)
            added = true
        }
        if added { haptic(.levelChange); persist() }
    }

    func addText(_ s: String) {
        let name = "Texto " + Self.stamp() + ".txt"
        let u = ownedDir.appendingPathComponent(name)
        try? s.write(to: u, atomically: true, encoding: .utf8)
        items.insert(ShelfItem(path: u.path, owned: true), at: 0)
        persist()
    }

    func addImage(_ img: NSImage) {
        guard let png = img.pngData else { return }
        let u = ownedDir.appendingPathComponent("Imagen " + Self.stamp() + ".png")
        try? png.write(to: u)
        items.insert(ShelfItem(path: u.path, owned: true), at: 0)
        persist()
    }

    func remove(_ item: ShelfItem) {
        if item.owned { try? FileManager.default.removeItem(at: item.url) }
        items.removeAll { $0.id == item.id }
        persist()
    }

    func clear() {
        for it in items where it.owned { try? FileManager.default.removeItem(at: it.url) }
        items.removeAll()
        persist()
    }

    func reveal(_ item: ShelfItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
    func open(_ item: ShelfItem) { NSWorkspace.shared.open(item.url) }

    /// Mueve todo a una carpeta (p. ej. Escritorio) — lo que NotchBox llama "mover archivos".
    func moveAll(to folder: URL) {
        for it in items where it.exists {
            let dest = folder.appendingPathComponent(it.name)
            try? FileManager.default.moveItem(at: it.url, to: unique(dest))
        }
        items.removeAll()
        persist()
    }

    private func unique(_ u: URL) -> URL {
        var candidate = u
        var n = 2
        let base = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = u.deletingLastPathComponent().appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidate
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: Date())
    }

    // MARK: Compartir

    static func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let svc = NSSharingService(named: .sendViaAirDrop), svc.canPerform(withItems: urls) else {
            NSSound.beep(); return
        }
        NSApp.activate(ignoringOtherApps: true)
        svc.perform(withItems: urls)
    }

    // MARK: Drop genérico (archivos, texto o imagen)

    static func loadDrop(_ providers: [NSItemProvider], files: @escaping ([URL]) -> Void,
                         text: ((String) -> Void)? = nil, image: ((NSImage) -> Void)? = nil) -> Bool {
        var handled = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { files([url]) } }
                }
            } else if let image, p.canLoadObject(ofClass: NSImage.self) {
                handled = true
                _ = p.loadObject(ofClass: NSImage.self) { img, _ in
                    if let img = img as? NSImage { DispatchQueue.main.async { image(img) } }
                }
            } else if let text, p.canLoadObject(ofClass: String.self) {
                handled = true
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    if let s { DispatchQueue.main.async { text(s) } }
                }
            }
        }
        return handled
    }
}
