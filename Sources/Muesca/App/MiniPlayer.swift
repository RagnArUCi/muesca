import AppKit
import SwiftUI
import WebKit
import Combine

/// Mini reproductor de YouTube que cuelga bajo el notch.
///
/// No "captura" el vídeo del navegador (eso exigiría permiso de grabación de
/// pantalla): reproduce el mismo vídeo en un WKWebView propio, en el mismo segundo,
/// y pausa el navegador. Fijado = siempre encima, en todos los Spaces y sobre apps a
/// pantalla completa; sin fijar = ventana normal que queda detrás al cambiar de app.
///
/// Lo que se aprendió probándolo (2026-11-25, macOS 27.2), para no repetirlo:
/// - El reproductor incrustado (`/embed` en iframe o como página) no arranca en
///   WKWebView: error 150/153 o se queda "sin empezar" con cualquier origen.
/// - La causa de fondo es el muro anti-bots de YouTube: a un WebView nuevo, sin
///   sesión, le muestra "Accede para confirmar que no eres un bot" (también en
///   m.youtube.com). Brave no lo ve porque ya tiene sesión, pero las cookies no se
///   comparten entre apps.
/// - Solución: página normal /watch con agente de Safari y un estilo que deja solo
///   el reproductor; si YouTube pide sesión, el usuario inicia sesión UNA vez dentro
///   del mini y la sesión queda guardada en el almacén de datos de Muesca.
/// - Un MP4 corriente sí se reproduce en este WebView: el problema no es WebKit.
final class MiniPlayer: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = MiniPlayer()

    @Published private(set) var isOpen = false
    @Published private(set) var loading = false
    @Published var pinned = true { didSet { applyLevel() } }
    @Published var message: String?
    /// YouTube muestra el muro "confirma que no eres un bot".
    @Published private(set) var needsLogin = false
    /// Se está mostrando la página de inicio de sesión de Google dentro del mini.
    @Published private(set) var loggingIn = false

    private var panel: MiniPanel?
    private var web: WKWebView?
    private var videoID: String?
    private var sourceBundle: String?
    private var sourceURL: String?
    private var sourcePID: pid_t?
    /// Solo diagnóstico (`muesca://mini?url=…&muted=1`): carga el vídeo silenciado.
    private var testMuted = false
    /// Última posición conocida del vídeo (se refresca cada 5 s mientras está abierto).
    /// Sirve para dejar la pestaña del navegador en ese punto aunque Muesca se cierre.
    private var lastTime: Double = 0
    private var positionTimer: Timer?

    /// De dónde salió el vídeo: la pestaña del navegador a la que hay que devolver la posición.
    private struct Source { let bundle: String; let url: String; let pid: pid_t; let videoID: String }
    private var source: Source? {
        guard let b = sourceBundle, let u = sourceURL, let p = sourcePID, let v = videoID else { return nil }
        return Source(bundle: b, url: u, pid: p, videoID: v)
    }
    private var start = 0
    private var videoFrame: NSRect?

    static let videoSize = NSSize(width: 448, height: 252)
    static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    // MARK: Abrir

    /// Toma lo que suena ahora (vídeo de YouTube en el navegador) y lo pasa al mini.
    func openFromNowPlaying() {
        let np = NowPlayingService.shared
        guard YouTubeService.isBrowser(np.bundleID) else {
            flash("Pon un vídeo de YouTube en Brave, Chrome, Safari, Edge o Arc.")
            return
        }
        loading = true
        let start = np.elapsed()
        YouTubeService.findCurrentVideo(bundle: np.bundleID, title: np.title) { [weak self] r in
            guard let self else { return }
            self.loading = false
            switch r {
            case .success(let found):
                if np.isPlaying { np.togglePlay() }   // pausa el navegador: no queremos doble audio
                // Si el mini ya tenía otro vídeo, su pestaña se queda en el punto donde iba.
                if self.isOpen, let old = self.source, old.url != found.url {
                    self.currentTime { t in self.syncBrowserTab(old, to: t) }
                }
                self.sourceBundle = np.bundleID
                self.sourceURL = found.url
                self.sourcePID = found.pid
                self.open(url: found.url, at: start)
            case .failure(.permission):
                self.flash("Permite que Muesca controle el navegador: Ajustes del Sistema → Privacidad → Automatización.")
                YouTubeService.openAutomationPrivacy()
            case .failure:
                self.flash("No encontré una pestaña de YouTube con ese vídeo.")
            }
        }
    }

    func open(url: String, at seconds: Double, muted: Bool = false) {
        testMuted = muted
        guard let id = YouTubeService.videoID(from: url) else { flash("Esa URL no es de un vídeo de YouTube."); return }
        videoID = id
        start = Int(max(0, seconds))
        ensurePanel()
        needsLogin = false
        loggingIn = false
        loadWatch()
        panel?.orderFrontRegardless()
        isOpen = true
        lastTime = Double(start)
        positionTimer?.invalidate()
        positionTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.currentTime { t in self?.lastTime = t }
        }
        haptic(.levelChange)
    }

    private func flash(_ s: String) {
        message = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.message == s { self?.message = nil }
        }
    }

    // MARK: Ventana

    private func ensurePanel() {
        if panel != nil { return }
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []   // autoplay con sonido
        cfg.websiteDataStore = .default()                   // la sesión de YouTube persiste
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = Self.safariUA
        w.navigationDelegate = self
        w.setValue(false, forKey: "drawsBackground")
        web = w

        let p = MiniPanel(contentRect: NSRect(origin: .zero, size: Self.videoSize),
                          styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovable = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        setVideoGeometry(p)
        let host = NSHostingView(rootView: MiniPlayerView(web: w, player: self))
        host.wantsLayer = true
        host.layer?.cornerRadius = 16
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        p.contentView = host
        panel = p
        placeUnderNotch()
        applyLevel()
    }

    private func setVideoGeometry(_ p: NSPanel) {
        p.contentAspectRatio = NSSize(width: 16, height: 9)
        p.minSize = NSSize(width: 256, height: 144)
        p.maxSize = NSSize(width: 1280, height: 720)
    }

    /// Justo debajo del notch, centrado: parece que el notch "suelta" la pantallita.
    private func placeUnderNotch() {
        guard let p = panel else { return }
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        let s = p.frame.size
        p.setFrameOrigin(NSPoint(x: screen.frame.midX - s.width / 2, y: top - s.height - 8))
    }

    private func applyLevel() {
        guard let p = panel else { return }
        if pinned {
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        } else {
            p.level = .normal
            // Sin fijar queda como una ventana más: al hacer clic en otra app se va
            // detrás. `moveToActiveSpace` hace que `show()` lo traiga al Space actual.
            p.collectionBehavior = [.managed, .moveToActiveSpace, .fullScreenAuxiliary]
        }
    }

    /// Trae el mini al frente (si quedó detrás de otras ventanas al soltar el fijado).
    /// Muesca no tiene Dock ni ⌘⇥, así que esta es la única forma de recuperarlo.
    func show() {
        guard isOpen, let p = panel else { return }
        p.orderFrontRegardless()
        p.makeKey()
        haptic(.alignment)
    }

    /// ⌥⌘M y muesca://mini: abre; si suena otro vídeo en el navegador, lo carga en
    /// el mini; si está abierto pero tapado, lo trae al frente; si ya está delante
    /// (es la ventana activa) o fijado, lo cierra.
    func toggleFromShortcut() {
        let np = NowPlayingService.shared
        if !isOpen || (np.isPlaying && YouTubeService.isBrowser(np.bundleID)) { openFromNowPlaying() }
        else if pinned || panel?.isKeyWindow == true { close() }
        else { show() }
    }

    func close() { close(syncBrowser: true) }

    /// Cierra el mini. Con `syncBrowser`, la pestaña de origen queda en el segundo
    /// por donde iba el mini (pausada), para poder seguir desde ahí en el navegador.
    func close(syncBrowser: Bool) {
        let src = syncBrowser && !loggingIn ? source : nil
        positionTimer?.invalidate(); positionTimer = nil
        panel?.orderOut(nil)
        isOpen = false
        needsLogin = false
        if loggingIn { endLoginGeometry() }
        loggingIn = false
        // Pausa y lee la posición en la misma llamada; luego vacía la página.
        let js = "(function(){var v=document.querySelector('video.html5-main-video')||document.querySelector('video');var t=v?v.currentTime:0;document.querySelectorAll('video').forEach(function(x){x.pause()});return t})()"
        web?.evaluateJavaScript(js) { [weak self] r, _ in
            guard let self else { return }
            let t = (r as? Double).flatMap { $0 > 0 ? $0 : nil } ?? self.lastTime
            if let src { self.syncBrowserTab(src, to: t) }
            self.web?.loadHTMLString("", baseURL: nil)
        }
    }

    /// Pone la pestaña de origen en el segundo `t` sin traer el navegador al frente.
    /// Cambiar la URL recarga la pestaña y YouTube puede arrancar solo: si en los
    /// 8 s siguientes el navegador se pone a sonar, se pausa (no queremos que suene
    /// de fondo al cerrar el mini).
    private func syncBrowserTab(_ src: Source, to t: Double) {
        let newURL = "https://www.youtube.com/watch?v=\(src.videoID)&t=\(Int(t))s"
        if sourceURL == src.url { sourceURL = newURL }
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = YouTubeService.replaceTab(pid: src.pid, bundle: src.bundle, oldURL: src.url, newURL: newURL, activate: false)
            guard ok else { return }
            DispatchQueue.main.async { Self.pauseIfAutoplays(bundle: src.bundle, tries: 16) }
        }
    }

    private static func pauseIfAutoplays(bundle: String, tries: Int) {
        let np = NowPlayingService.shared
        if np.isPlaying && np.bundleID == bundle && !MiniPlayer.shared.isOpen { np.togglePlay(); return }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { pauseIfAutoplays(bundle: bundle, tries: tries - 1) }
    }

    /// Al salir de Muesca con el mini abierto: deja la pestaña en la última posición
    /// conocida (síncrono; no da tiempo a leer el vídeo ni a vigilar el autoplay).
    func syncOnQuit() {
        guard isOpen, let src = source else { return }
        let newURL = "https://www.youtube.com/watch?v=\(src.videoID)&t=\(Int(lastTime))s"
        _ = YouTubeService.replaceTab(pid: src.pid, bundle: src.bundle, oldURL: src.url, newURL: newURL, activate: false)
    }

    // MARK: Carga del vídeo

    /// Página de vídeo normal de YouTube con aspecto de Safari; un estilo inyectado
    /// esconde todo menos el reproductor, que ocupa la ventana entera.
    private func loadWatch() {
        guard let id = videoID, let web else { return }
        let css = "#masthead-container,#secondary,#below,ytd-watch-metadata,#comments,tp-yt-app-drawer,ytd-miniplayer,#chat,ytd-popup-container,.ytp-chrome-top,.ytp-ce-element,.ytp-paid-content-overlay{display:none!important} html,body,ytd-app{background:#000!important;overflow:hidden!important} #movie_player,.html5-video-player{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;z-index:2147483647!important;background:#000!important} .html5-video-container,video.html5-main-video{width:100vw!important;height:100vh!important;left:0!important;top:0!important;object-fit:contain!important}"
        let js = "(function(){if(!/youtube\\.com$/.test(location.hostname))return;var s=document.createElement('style');s.textContent=\"\(css)\";(document.head||document.documentElement).appendChild(s);setInterval(function(){window.dispatchEvent(new Event('resize'))},1500);})();"
        let ucc = web.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        ucc.addUserScript(Self.kickScript)
        // Bloqueo de anuncios (Services/AdBlock.swift): script que va antes de cargar la página.
        let adblock = UserDefaults.standard.bool(forKey: Pref.miniAdBlock)
        if adblock { ucc.addUserScript(AdBlock.script) }
        if testMuted {
            ucc.addUserScript(WKUserScript(source: "setInterval(function(){document.querySelectorAll('video').forEach(function(v){v.muted=true})},200)",
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let start = self.start
        AdBlock.apply(enabled: adblock, to: ucc) {
            if let u = URL(string: "https://www.youtube.com/watch?v=\(id)&t=\(start)s") { web.load(URLRequest(url: u)) }
        }
        for delay in [2.0, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.clickIfNotPlaying() }
        }
        for delay in [3.5, 7.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.checkBotWall() }
        }
    }

    /// YouTube no respeta autoplay en un WKWebView: le damos al play nosotros en cuanto
    /// aparece el <video> (reintenta 10 s y se retira; si luego el usuario pausa, no
    /// lo vuelve a arrancar).
    static let kickScript = WKUserScript(source: """
    (function(){var n=0;var t=setInterval(function(){
      var v=document.querySelector('video.html5-main-video')||document.querySelector('video');
      var p=document.getElementById('movie_player');
      if(v){ if(v.paused || v.readyState===0){ if(p&&p.playVideo){p.playVideo();} else { v.play().catch(function(){}); } }
             else { clearInterval(t); } }
      if(++n>20) clearInterval(t);
    },500);})();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)

    /// Clic sintético de AppKit en el centro del vídeo (YouTube a veces exige un
    /// gesto de usuario). No mueve el ratón del usuario.
    private func clickIfNotPlaying() {
        guard let web, let win = web.window, !loggingIn, !needsLogin else { return }
        web.evaluateJavaScript("(function(){var v=document.querySelector('video.html5-main-video');return !!(v && !v.paused && v.readyState>0)})()") { r, _ in
            guard (r as? Bool) != true else { return }
            win.makeKey()   // un panel que no es key se "come" el primer clic
            let center = web.convert(NSPoint(x: web.bounds.midX, y: web.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    win.sendEvent(e)
                }
            }
        }
    }

    private func checkBotWall() {
        guard let web, isOpen, !loggingIn, !needsLogin else { return }
        let js = """
        (function(){var r=window.ytInitialPlayerResponse;var st=(r&&r.playabilityStatus)?r.playabilityStatus.status:'';
        var t=document.body?document.body.innerText:'';
        if(st==='LOGIN_REQUIRED'||/no eres un bot|not a bot|confirm you.re not a bot/i.test(t))return 'login';return st||'';})()
        """
        web.evaluateJavaScript(js) { [weak self] r, _ in
            if (r as? String) == "login" { self?.needsLogin = true }
        }
    }

    // MARK: Inicio de sesión (una sola vez)

    func startLogin() {
        guard let id = videoID, let web, let p = panel else { return }
        needsLogin = false
        loggingIn = true
        videoFrame = p.frame
        // Ventana más alta para el formulario de Google, sin la proporción 16:9.
        p.contentAspectRatio = NSSize(width: 0, height: 0)
        p.resizeIncrements = NSSize(width: 1, height: 1)
        p.minSize = NSSize(width: 360, height: 480)
        p.maxSize = NSSize(width: 1000, height: 1000)
        let f = p.frame
        p.setFrame(NSRect(x: f.midX - 230, y: f.maxY - 640, width: 460, height: 640), display: true, animate: true)
        p.makeKey()
        web.configuration.userContentController.removeAllUserScripts()
        let next = "/watch?v=\(id)&t=\(start)s"
        var c = URLComponents(string: "https://accounts.google.com/ServiceLogin")!
        c.queryItems = [.init(name: "service", value: "youtube"), .init(name: "hl", value: "es"),
                        .init(name: "continue", value: "https://www.youtube.com/signin?action_handle_signin=true&app=desktop&next=" + (next.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? next))]
        web.load(URLRequest(url: c.url!))
    }

    private func endLoginGeometry() {
        guard let p = panel else { return }
        setVideoGeometry(p)
        if let vf = videoFrame { p.setFrame(vf, display: true, animate: true) }
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        // De vuelta en YouTube tras iniciar sesión → al vídeo, en su sitio y tamaño.
        guard loggingIn, let host = w.url?.host, host.hasSuffix("youtube.com"),
              w.url?.path.hasPrefix("/signin") == false else { return }
        loggingIn = false
        endLoginGeometry()
        loadWatch()
    }

    // MARK: Volver al navegador

    func backToBrowser() {
        currentTime { [weak self] t in
            guard let self, let id = self.videoID else { return }
            let newURL = "https://www.youtube.com/watch?v=\(id)&t=\(Int(t))s"
            if let bundle = self.sourceBundle, let old = self.sourceURL, let pid = self.sourcePID {
                // Recoloca la pestaña original en el segundo actual (no abre otra pestaña),
                // en la misma instancia del navegador donde estaba.
                DispatchQueue.global().async {
                    let ok = YouTubeService.replaceTab(pid: pid, bundle: bundle, oldURL: old, newURL: newURL, activate: true)
                    DispatchQueue.main.async {
                        if !ok { YouTubeService.openInBrowser(id: id, at: t) }
                        self.close(syncBrowser: false)
                    }
                }
            } else {
                YouTubeService.openInBrowser(id: id, at: t)
                self.close(syncBrowser: false)
            }
        }
    }

    private func currentTime(_ done: @escaping (Double) -> Void) {
        guard let web else { done(Double(start)); return }
        web.evaluateJavaScript("(document.querySelector('video.html5-main-video')||{}).currentTime||0") { [start] r, _ in
            let t = (r as? Double) ?? 0
            done(t > 0 ? t : Double(start))
        }
    }

    /// Diagnóstico (`muesca://mini-status`): estado real del vídeo en
    /// Application Support/Muesca/mini-status.json.
    func writeStatus() {
        guard let web else { return }
        let js = """
        JSON.stringify((function(){var v=document.querySelector('video.html5-main-video')||document.querySelector('video')||{};
        var p=document.getElementById('movie_player');
        return {href:location.href,t:v.currentTime||0,paused:v.paused,rs:v.readyState,
                st:(p&&p.getPlayerState)?p.getPlayerState():'na',
                ads:window.__muescaAB||null,txt:(document.body?document.body.innerText:'').replace(/\\s+/g,' ').slice(0,200)};})())
        """
        web.evaluateJavaScript(js) { [weak self] r, e in
            var s = (r as? String) ?? "{\"error\":\"\(e?.localizedDescription ?? "nil")\"}"
            if s.hasSuffix("}") { s.removeLast(); s += ",\"needsLogin\":\(self?.needsLogin ?? false),\"loggingIn\":\(self?.loggingIn ?? false),\"lastTime\":\(self?.lastTime ?? 0)}" }
            try? s.write(to: Store.directory.appendingPathComponent("mini-status.json"), atomically: true, encoding: .utf8)
        }
    }
}

final class MiniPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: Vista

struct MiniPlayerView: View {
    let web: WKWebView
    @ObservedObject var player: MiniPlayer
    @Local private var hover = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
            WebViewRep(view: web)
            if player.needsLogin { loginPrompt }
            // Barra superior: aparece al pasar el ratón. Sirve para arrastrar la ventana.
            HStack(spacing: 6) {
                if !player.loggingIn {
                    MiniButton(symbol: player.pinned ? "pin.fill" : "pin", tint: player.pinned ? .orange : .white,
                               help: player.pinned ? "Fijado encima de todo (clic para soltar)" : "Fijar encima de todo") { player.pinned.toggle() }
                }
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 26)
                    .overlay(Capsule().fill(.white.opacity(0.5)).frame(width: 36, height: 4))
                if !player.loggingIn {
                    MiniButton(symbol: "arrow.up.forward.app", help: "Volver al navegador en este punto") { player.backToBrowser() }
                }
                MiniButton(symbol: "xmark", help: "Cerrar") { player.close() }
            }
            .padding(6)
            .background(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom))
            .opacity(hover || player.loggingIn ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .onHover { hover = $0 }
        .preferredColorScheme(.dark)
    }

    private var loginPrompt: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 24)).foregroundStyle(.white.opacity(0.8))
            Text("YouTube pide iniciar sesión").font(.system(size: 13, weight: .semibold))
            Text("Solo esta vez: la sesión se queda guardada en Muesca.")
                .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("Iniciar sesión") { player.startLogin() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                Button("Seguir en el navegador") { player.backToBrowser() }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
    }
}

struct MiniButton: View {
    var symbol: String
    var tint: Color = .white
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.black.opacity(0.55)))
        }
        .buttonStyle(.plain).help(help)
    }
}

/// Zona que mueve la ventana al arrastrar (el WKWebView se come los clics, así que
/// `isMovableByWindowBackground` no basta).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
        override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ v: DragView, context: Context) {}
}
