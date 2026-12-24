import Foundation
import Combine

struct Note: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String = ""
    var updated = Date()
    var title: String {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return first.isEmpty ? "Nota vacía" : String(first.prefix(40))
    }
}

struct Snippet: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var content: String
    var group: String
}

/// Notas rápidas (autoguardado) y fragmentos reutilizables agrupados.
final class NotesService: ObservableObject {
    static let shared = NotesService()

    @Published var notes: [Note] { didSet { Store.save(notes, to: "notes") } }
    @Published var snippets: [Snippet] { didSet { Store.save(snippets, to: "snippets") } }

    init() {
        notes = Store.load([Note].self, from: "notes") ?? [Note(text: "")]
        snippets = Store.load([Snippet].self, from: "snippets") ?? [
            Snippet(title: "Firma", content: "Un saludo,\n— Enviado desde mi Mac", group: "Personal"),
            Snippet(title: "Saludo", content: "¡Hola! Gracias por escribir, te respondo enseguida.", group: "Trabajo"),
        ]
        if notes.isEmpty { notes = [Note()] }
    }

    var groups: [String] { Array(Set(snippets.map(\.group))).sorted() }

    func newNote() -> Note {
        let n = Note()
        notes.insert(n, at: 0)
        return n
    }

    func update(_ id: UUID, text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        notes[i].text = text
        notes[i].updated = Date()
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if notes.isEmpty { notes = [Note()] }
    }
}
