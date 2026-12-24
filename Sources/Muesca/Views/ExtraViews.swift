import SwiftUI
import AppKit
import AVFoundation
import WebKit
import Translation

// MARK: Traductor (Translation de Apple: local, sin claves ni coste)

struct TranslateView: View {
    @AppStorage(Pref.translateTarget) var target = "es"
    @Local private var input = ""
    @Local private var output = ""
    @Local private var config: TranslationSession.Configuration?
    @Local private var error: String?
    @Local private var busy = false

    static let languages: [(String, String)] = [
        ("es", "Español"), ("en", "Inglés"), ("fr", "Francés"), ("de", "Alemán"), ("it", "Italiano"),
        ("pt", "Portugués"), ("ja", "Japonés"), ("zh", "Chino"), ("ko", "Coreano"), ("ru", "Ruso"),
        ("ar", "Árabe"), ("nl", "Neerlandés"), ("tr", "Turco"), ("pl", "Polaco"), ("uk", "Ucraniano"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Card(padding: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Detectar idioma").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        Button("Pegar") { input = NSPasteboard.general.string(forType: .string) ?? input; translate() }
                            .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(.blue)
                    }
                    TextEditor(text: $input).font(.system(size: 12.5)).scrollContentBackground(.hidden)
                }
            }
            VStack {
                IconButton(symbol: "arrow.right.circle.fill", size: 18, tint: .blue, help: "Traducir (⌘↩)") { translate() }
                    .keyboardShortcut(.return, modifiers: .command)
                if busy { ProgressView().controlSize(.small) }
            }
            Card(padding: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Picker("", selection: $target) {
                            ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        .labelsHidden().controlSize(.small).frame(width: 120)
                        .onChange(of: target) { _, _ in translate() }
                        Spacer()
                        Button("Copiar") { ClipboardService.shared.copyText(output); haptic(.generic) }
                            .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(.blue)
                            .disabled(output.isEmpty)
                    }
                    ScrollView {
                        Text(error ?? (output.isEmpty ? "La traducción aparecerá aquí" : output))
                            .font(.system(size: 12.5))
                            .foregroundStyle(error != nil ? .red : output.isEmpty ? .white.opacity(0.35) : .white)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .translationTask(config) { session in
            do {
                let r = try await session.translate(input)
                await MainActor.run { output = r.targetText; error = nil; busy = false }
            } catch {
                await MainActor.run {
                    self.error = "No se pudo traducir: \(error.localizedDescription). Si es la primera vez, macOS puede pedir descargar el idioma."
                    busy = false
                }
            }
        }
    }

    private func translate() {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        busy = true
        let tgt = Locale.Language(identifier: target)
        if config?.target == tgt { config?.invalidate() } else { config = .init(source: nil, target: tgt) }
    }
}

// MARK: Asistente IA

struct AIView: View {
    @ObservedObject var ai = AIService.shared
    @Local private var prompt = ""

    var body: some View {
        VStack(spacing: 6) {
            if !ai.hasKey {
                EmptyState(symbol: "key.fill", title: "Añade tu clave de Anthropic",
                           subtitle: "Ajustes → IA. Se guarda cifrada en tu Llavero, nunca en texto plano.")
                Button("Abrir Ajustes") { (NSApp.delegate as? AppDelegate)?.openSettings() }.controlSize(.small)
            } else if ai.messages.isEmpty {
                EmptyState(symbol: "sparkles", title: "Pregunta lo que sea",
                           subtitle: "Atajo: ⌥⌘K desde cualquier app.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(ai.messages) { m in
                                HStack(alignment: .top) {
                                    if m.role == "user" { Spacer(minLength: 60) }
                                    Text(m.text.isEmpty ? "…" : (try? AttributedString(markdown: m.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(m.text))
                                        .font(.system(size: 12))
                                        .textSelection(.enabled)
                                        .padding(8)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(m.role == "user" ? Color.blue.opacity(0.55) : .white.opacity(0.08)))
                                        .contextMenu { Button("Copiar") { ClipboardService.shared.copyText(m.text) } }
                                    if m.role != "user" { Spacer(minLength: 60) }
                                }
                                .id(m.id)
                            }
                        }
                    }
                    .onChange(of: ai.messages.last?.text) { _, _ in
                        if let id = ai.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
            if let e = ai.error { Text(e).font(.system(size: 10)).foregroundStyle(.red).lineLimit(2) }
            HStack(spacing: 6) {
                DarkField(placeholder: ai.busy ? "Pensando…" : "Pregunta a Claude…", text: $prompt) { send() }
                if ai.busy {
                    IconButton(symbol: "stop.fill", size: 12, help: "Detener") { ai.cancel() }
                } else {
                    IconButton(symbol: "arrow.up.circle.fill", size: 15, tint: .blue, help: "Enviar") { send() }
                }
                IconButton(symbol: "trash", size: 11, help: "Nueva conversación") { ai.reset() }
            }
            .disabled(!ai.hasKey)
        }
    }

    private func send() { ai.ask(prompt); prompt = "" }
}

// MARK: Espejo (cámara)

struct MirrorView: View {
    @Local private var status = AVCaptureDevice.authorizationStatus(for: .video)
    var body: some View {
        Group {
            switch status {
            case .authorized:
                CameraPreview().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(width: 300).frame(maxHeight: .infinity)
            case .notDetermined:
                VStack(spacing: 8) {
                    EmptyState(symbol: "camera", title: "Espejo", subtitle: "Mírate antes de una videollamada. Nada se graba.")
                    Button("Permitir cámara") {
                        AVCaptureDevice.requestAccess(for: .video) { _ in
                            DispatchQueue.main.async { status = AVCaptureDevice.authorizationStatus(for: .video) }
                        }
                    }
                    .controlSize(.small)
                }
            default:
                VStack(spacing: 8) {
                    EmptyState(symbol: "camera.fill", title: "Sin acceso a la cámara", subtitle: "Actívalo en Ajustes del Sistema → Privacidad → Cámara.")
                    Button("Abrir Privacidad") { CalendarService.openPrivacy("Privacy_Camera") }.controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// La sesión de captura vive solo mientras la vista existe: al cambiar de pestaña
/// o plegar el notch se apaga la cámara (y su luz verde).
struct CameraPreview: NSViewRepresentable {
    final class PreviewView: NSView {
        let session = AVCaptureSession()
        let layerPreview: AVCaptureVideoPreviewLayer
        override init(frame: NSRect) {
            layerPreview = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: frame)
            wantsLayer = true
            layerPreview.videoGravity = .resizeAspectFill
            layer = layerPreview
            if let dev = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
                session.addInput(input)
            }
            if let c = layerPreview.connection, c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = true
            }
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }
        required init?(coder: NSCoder) { fatalError() }
        deinit { let s = session; DispatchQueue.global().async { s.stopRunning() } }
    }
    func makeNSView(context: Context) -> PreviewView { PreviewView(frame: .zero) }
    func updateNSView(_ v: PreviewView, context: Context) {}
    static func dismantleNSView(_ v: PreviewView, coordinator: ()) {
        let s = v.session
        DispatchQueue.global().async { s.stopRunning() }
    }
}

// MARK: Apps

struct AppsView: View {
    @ObservedObject var apps = AppsService.shared
    @Local private var query = ""
    let close: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            DarkField(placeholder: "Buscar aplicaciones…", text: $query) {
                if let first = results.first { apps.launch(first); close() }
            }
            let list = results
            if list.isEmpty {
                EmptyState(symbol: "square.grid.2x2", title: query.isEmpty ? "Sin favoritas" : "Sin resultados",
                           subtitle: query.isEmpty ? "Busca una app y fíjala con clic derecho." : "")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 6), count: 9), spacing: 8) {
                        ForEach(list, id: \.self) { path in
                            VStack(spacing: 3) {
                                Image(nsImage: apps.icon(path)).resizable().frame(width: 40, height: 40)
                                Text(apps.name(path)).font(.system(size: 9.5)).lineLimit(1)
                            }
                            .frame(width: 72, height: 62)
                            .contentShape(Rectangle())
                            .onTapGesture { apps.launch(path); close() }
                            .contextMenu {
                                Button(apps.favorites.contains(path) ? "Quitar de favoritas" : "Añadir a favoritas") { apps.toggleFavorite(path) }
                                Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var results: [String] {
        if query.isEmpty { return apps.favorites }
        return apps.all.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(36).map(\.path)
    }
}

// MARK: Web

struct WebTabView: View {
    @ObservedObject var apps = AppsService.shared
    @AppStorage(Pref.webHome) var home = "https://www.google.com"
    @Local private var address = ""
    @Local private var url: URL?
    @StateObject private var web = WebState()

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left", size: 11) { web.view.goBack() }
                IconButton(symbol: "chevron.right", size: 11) { web.view.goForward() }
                IconButton(symbol: "arrow.clockwise", size: 11) { web.view.reload() }
                DarkField(placeholder: "Busca o escribe una web", text: $address) { go(address) }
                IconButton(symbol: "star", size: 11, help: "Guardar marcador") {
                    if let u = web.view.url?.absoluteString, !apps.bookmarks.contains(u) { apps.bookmarks.append(u) }
                }
                Menu {
                    ForEach(apps.bookmarks, id: \.self) { b in Button(b) { go(b) } }
                    if !apps.bookmarks.isEmpty { Divider(); Button("Borrar marcadores") { apps.bookmarks = [] } }
                } label: { Image(systemName: "bookmark") }
                .menuStyle(.borderlessButton).frame(width: 28)
                IconButton(symbol: "safari", size: 11, help: "Abrir en el navegador") { if let u = web.view.url { NSWorkspace.shared.open(u) } }
            }
            WebViewRep(view: web.view)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .onAppear { if web.view.url == nil { go(home) } }
        .onReceive(web.$currentURL) { if let u = $0 { address = u } }
    }

    private func go(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let u: URL?
        if t.contains(".") && !t.contains(" ") {
            u = URL(string: t.hasPrefix("http") ? t : "https://" + t)
        } else {
            u = URL(string: "https://www.google.com/search?q=" + (t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? t))
        }
        if let u { web.view.load(URLRequest(url: u)) }
    }
}

/// El WKWebView se conserva entre aperturas del notch (no se recarga la página).
final class WebState: NSObject, ObservableObject, WKNavigationDelegate {
    static let sharedView: WKWebView = {
        let v = WKWebView(frame: .zero)
        // Agente móvil: las webs se ven compactas, que es lo que cabe en el notch.
        v.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        v.allowsBackForwardNavigationGestures = true
        return v
    }()
    let view = WebState.sharedView
    @Published var currentURL: String?
    override init() {
        super.init()
        view.navigationDelegate = self
        currentURL = view.url?.absoluteString
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { currentURL = w.url?.absoluteString }
}

struct WebViewRep: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
