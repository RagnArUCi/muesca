import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Bandeja

struct ShelfView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var shelf = ShelfService.shared
    @Local private var airTarget = false
    @Local private var shelfTarget = false

    var body: some View {
        HStack(spacing: 10) {
            Card(padding: 8) {
                VStack(spacing: 6) {
                    if shelf.items.isEmpty {
                        EmptyState(symbol: "tray.and.arrow.down", title: "Suelta archivos aquí",
                                   subtitle: "Arrastra cualquier archivo, imagen o texto hacia el notch.\nLuego sácalo arrastrando a donde quieras.")
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shelf.items) { item in ShelfTile(item: item) }
                            }
                            .padding(.horizontal, 2)
                        }
                        .frame(maxHeight: .infinity)
                        HStack(spacing: 6) {
                            Text("\(shelf.items.count) elemento\(shelf.items.count == 1 ? "" : "s")")
                                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                            Spacer()
                            SmallButton("Mover al Escritorio", "arrow.right.doc.on.clipboard") {
                                shelf.moveAll(to: FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0])
                            }
                            SmallButton("AirDrop todo", "airplayaudio") { ShelfService.airDrop(shelf.items.map(\.url)) }
                            SmallButton("Vaciar", "trash") { withAnimation { shelf.clear() } }
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(shelfTarget ? Color.accentColor : .clear, lineWidth: 2))
            .onDrop(of: [.fileURL, .image, .plainText], isTargeted: $shelfTarget) { p in
                vm.dragActive = false
                return ShelfService.loadDrop(p, files: { shelf.add(urls: $0) }, text: { shelf.addText($0) }, image: { shelf.addImage($0) })
            }

            // Zona AirDrop: soltar aquí abre directamente el selector de AirDrop.
            VStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(airTarget ? .white : Color.accentColor)
                Text("AirDrop").font(.system(size: 12, weight: .semibold))
                Text("Suelta para enviar").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(width: 130)
            .frame(maxHeight: .infinity)
            .background((airTarget ? Color.accentColor.opacity(0.45) : Color.clear), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(airTarget ? 0 : 0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .onDrop(of: [.fileURL], isTargeted: $airTarget) { providers in
                vm.dragActive = false
                var urls: [URL] = []
                let group = DispatchGroup()
                for p in providers {
                    group.enter()
                    _ = p.loadObject(ofClass: URL.self) { u, _ in
                        if let u { DispatchQueue.main.async { urls.append(u) } }
                        group.leave()
                    }
                }
                group.notify(queue: .main) { ShelfService.airDrop(urls) }
                return true
            }
        }
    }
}

struct SmallButton: View {
    let title: String, symbol: String, action: () -> Void
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.action = action }
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    @Local private var hover = false
    var body: some View {
        VStack(spacing: 4) {
            FileThumb(url: item.url).frame(width: 58, height: 58)
            Text(item.name).font(.system(size: 10)).lineLimit(2).multilineTextAlignment(.center).frame(width: 78)
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(hover ? 0.12 : 0)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { withAnimation { ShelfService.shared.remove(item) } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white, .gray)
                }
                .buttonStyle(.plain).offset(x: 3, y: -3)
            }
        }
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { ShelfService.shared.open(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Abrir") { ShelfService.shared.open(item) }
            Button("Mostrar en Finder") { ShelfService.shared.reveal(item) }
            Button("Enviar por AirDrop") { ShelfService.airDrop([item.url]) }
            Button("Copiar ruta") { ClipboardService.shared.copyText(item.path) }
            Divider()
            Button("Quitar de la bandeja") { ShelfService.shared.remove(item) }
        }
        .help(item.path)
    }
}

/// Miniatura real del archivo (QuickLook vía NSWorkspace) o su icono.
struct FileThumb: View {
    let url: URL
    var body: some View {
        if ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff"].contains(url.pathExtension.lowercased()),
           let img = NSImage(contentsOf: url) {
            Image(nsImage: img).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
        }
    }
}

// MARK: Portapapeles

struct ClipboardView: View {
    @ObservedObject var clip = ClipboardService.shared
    @Local private var query = ""
    @Local private var selected: ClipItem.ID?
    @Local private var filter: ClipItem.Kind?
    let close: () -> Void

    private var filtered: [ClipItem] {
        clip.items.filter { it in
            (filter == nil || it.kind == filter) &&
            (query.isEmpty || (it.text ?? "").localizedCaseInsensitiveContains(query) || (it.sourceApp ?? "").localizedCaseInsensitiveContains(query))
        }
        .sorted { ($0.pinned ? 1 : 0, $0.date) > ($1.pinned ? 1 : 0, $1.date) }
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    DarkField(placeholder: "Buscar en el portapapeles…", text: $query) {
                        if let first = filtered.first { clip.copy(first); close() }
                    }
                    Picker("", selection: $filter) {
                        Text("Todo").tag(ClipItem.Kind?.none)
                        Text("Texto").tag(ClipItem.Kind?.some(.text))
                        Text("Enlaces").tag(ClipItem.Kind?.some(.link))
                        Text("Imágenes").tag(ClipItem.Kind?.some(.image))
                        Text("Archivos").tag(ClipItem.Kind?.some(.file))
                        Text("Colores").tag(ClipItem.Kind?.some(.color))
                    }
                    .labelsHidden().frame(width: 95).controlSize(.small)
                    IconButton(symbol: "trash", size: 11, help: "Borrar historial (conserva los fijados)") { clip.clear() }
                }
                if filtered.isEmpty {
                    EmptyState(symbol: "doc.on.clipboard", title: query.isEmpty ? "Historial vacío" : "Sin coincidencias",
                               subtitle: query.isEmpty ? "Todo lo que copies (⌘C) aparecerá aquí." : "")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 3) {
                            ForEach(filtered) { item in
                                ClipRow(item: item, selected: selected == item.id)
                                    .onHover { if $0 { selected = item.id } }
                                    .onTapGesture { clip.copy(item); close() }
                                    .onDrag { clip.itemProvider(for: item) }
                                    .contextMenu {
                                        Button("Copiar") { clip.copy(item) }
                                        Button(item.pinned ? "Desfijar" : "Fijar") { clip.togglePin(item) }
                                        if item.kind == .text || item.kind == .link { Button("Guardar como fragmento") {
                                            NotesService.shared.snippets.append(Snippet(title: String(item.preview.prefix(30)), content: item.text ?? "", group: "Del portapapeles"))
                                        } }
                                        Button("Añadir a la bandeja") {
                                            if item.kind == .file { ShelfService.shared.add(urls: clip.fileURLs(for: item)) }
                                            else if item.kind == .image, let img = clip.image(for: item) { ShelfService.shared.addImage(img) }
                                            else { ShelfService.shared.addText(item.text ?? "") }
                                        }
                                        Divider()
                                        Button("Eliminar") { clip.delete(item) }
                                    }
                            }
                        }
                    }
                }
            }
            ClipPreview(item: clip.items.first { $0.id == selected } ?? filtered.first)
                .frame(width: 230)
        }
    }
}

struct ClipRow: View {
    let item: ClipItem
    let selected: Bool
    @ObservedObject var clip = ClipboardService.shared

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 22, height: 22)
            Text(item.preview.replacingOccurrences(of: "\n", with: " ⏎ "))
                .font(.system(size: 11.5)).lineLimit(1)
            Spacer()
            if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.orange) }
            Text(item.date, format: .relative(presentation: .numeric))
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
            Button { clip.togglePin(item) } label: {
                Image(systemName: item.pinned ? "pin.slash" : "pin").font(.system(size: 10))
            }
            .buttonStyle(.plain).opacity(selected ? 0.8 : 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(selected ? 0.13 : 0.04)))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch item.kind {
        case .image:
            if let img = clip.image(for: item) { Image(nsImage: img).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 4)) }
            else { Image(systemName: "photo") }
        case .file:
            Image(nsImage: NSWorkspace.shared.icon(forFile: clip.fileURLs(for: item).first?.path ?? "/")).resizable()
        case .color:
            RoundedRectangle(cornerRadius: 5).fill(Color(hex: item.text ?? "") ?? .gray)
        case .link:
            Image(systemName: "link").foregroundStyle(.blue)
        case .text:
            Image(systemName: "text.alignleft").foregroundStyle(.white.opacity(0.6))
        }
    }
}

struct ClipPreview: View {
    let item: ClipItem?
    @ObservedObject var clip = ClipboardService.shared
    var body: some View {
        Card(padding: 10) {
            if let item {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(kindName(item.kind)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        if let app = item.sourceApp { Text(app).font(.system(size: 10)).foregroundStyle(.white.opacity(0.4)) }
                    }
                    switch item.kind {
                    case .image:
                        if let img = clip.image(for: item) {
                            Image(nsImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    case .color:
                        RoundedRectangle(cornerRadius: 10).fill(Color(hex: item.text ?? "") ?? .gray)
                        Text(item.text ?? "").font(.system(size: 13, weight: .semibold, design: .monospaced))
                    default:
                        ScrollView { Text(item.text ?? "").font(.system(size: 11)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    if let t = item.text, item.kind == .text {
                        Text("\(t.count) caracteres · \(t.split(whereSeparator: \.isWhitespace).count) palabras")
                            .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                    }
                }
            } else {
                EmptyState(symbol: "eye", title: "Vista previa")
            }
        }
    }
    private func kindName(_ k: ClipItem.Kind) -> String {
        switch k { case .text: "TEXTO"; case .image: "IMAGEN"; case .file: "ARCHIVO"; case .color: "COLOR"; case .link: "ENLACE" }
    }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = Int(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
