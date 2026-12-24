import AppKit
import SwiftUI
import ServiceManagement
import Carbon.HIToolbox

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // sin icono en el Dock
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controllers: [NotchWindowController] = []
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var appliedMenuBarIcon = true

    func applicationDidFinishLaunching(_ n: Notification) {
        Pref.registerDefaults()
        NowPlayingService.shared.start()
        ClipboardService.shared.start()
        BatteryService.shared.start()
        AppsService.shared.scan()

        buildControllers()
        buildStatusItem()
        registerHotKeys()

        let nc = NotificationCenter.default, wc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        wc.addObserver(self, selector: #selector(checkFullscreen), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wc.addObserver(self, selector: #selector(checkFullscreen), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)

        if !UserDefaults.standard.bool(forKey: "didOnboard") {
            UserDefaults.standard.set(true, forKey: "didOnboard")
            // Primera vez: enseñamos el notch abierto un momento para que se descubra.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.primary?.open(tab: .home)
            }
        }
    }

    /// muesca://open[/pestaña], muesca://close, muesca://toggle[/pestaña],
    /// muesca://play-pause, muesca://next, muesca://previous, muesca://settings
    /// Pensado para Atajos de macOS, Raycast, Alfred o scripts.
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls where u.scheme == "muesca" {
            let tab = u.pathComponents.dropFirst().first.flatMap(NotchTab.init)
            switch u.host {
            case "open": primary?.open(tab: tab)
            case "close": primary?.close()
            case "toggle": primary?.toggle(tab: tab)
            case "play-pause": NowPlayingService.shared.togglePlay()
            case "next": NowPlayingService.shared.next()
            case "previous": NowPlayingService.shared.previous()
            case "settings": openSettings()
            case "quit": NSApp.terminate(nil)   // salida limpia (guarda y devuelve la posición del mini)
            case "menubar":   // muesca://menubar/on | muesca://menubar/off
                UserDefaults.standard.set(u.lastPathComponent != "off", forKey: Pref.showMenuBarIcon)
            case "snapshot": primary?.snapshot()
            case "mini-status": MiniPlayer.shared.writeStatus()
            case "yt-lookup":   // diagnóstico: busca el vídeo sin abrir el mini → youtube-lookup.txt
                let np = NowPlayingService.shared
                YouTubeService.findCurrentVideo(bundle: np.bundleID, title: np.title) { r in
                    let line = "\nresultado: \(r)\n"
                    let url = Store.directory.appendingPathComponent("youtube-lookup.txt")
                    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
                }
            case "mini-login": MiniPlayer.shared.startLogin()
            case "mini":   // muesca://mini  ó  muesca://mini?url=<youtube>&t=<seg>
                let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems
                if let url = q?.first(where: { $0.name == "url" })?.value {
                    MiniPlayer.shared.open(url: url, at: Double(q?.first(where: { $0.name == "t" })?.value ?? "0") ?? 0,
                                           muted: q?.first(where: { $0.name == "muted" })?.value == "1")
                } else { MiniPlayer.shared.toggleFromShortcut() }
            case "login":   // muesca://login/on | muesca://login/off
                if let err = LoginItem.set(u.lastPathComponent != "off") { NSLog("Muesca: login item: \(err)") }
            default: break
            }
        }
    }

    func applicationWillTerminate(_ n: Notification) {
        MiniPlayer.shared.syncOnQuit()
        NowPlayingService.shared.stop()
        ClipboardService.shared.quitCleanup()
        Store.flush()
    }

    private var primary: NotchWindowController? { controllers.first }

    // MARK: Pantallas

    private var lastDisplayMode = ""

    @objc private func defaultsChanged() {
        let mode = UserDefaults.standard.string(forKey: Pref.displayMode) ?? "notch"
        if mode != lastDisplayMode { buildControllers() }
        // Solo si cambia: asignar `isVisible` hace que AppKit escriba en UserDefaults,
        // lo que vuelve a disparar esta notificación → recursión infinita (crash visto).
        // El getter de `isVisible` no se actualiza al instante, así que se compara con
        // el último valor aplicado por nosotros y se aplica fuera de la notificación.
        let show = UserDefaults.standard.bool(forKey: Pref.showMenuBarIcon)
        guard show != appliedMenuBarIcon else { return }
        appliedMenuBarIcon = show
        DispatchQueue.main.async { [weak self] in self?.statusItem?.isVisible = show }
    }

    /// Con el icono oculto no queda menú: volver a abrir Muesca (Finder, Spotlight,
    /// Launchpad) abre los Ajustes para poder recuperarlo.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    @objc private func screensChanged() {
        // Al conectar/desconectar monitores las coordenadas cambian: se rehace todo.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.buildControllers() }
    }

    private func buildControllers() {
        controllers.forEach { $0.teardown() }
        controllers.removeAll()
        let mode = UserDefaults.standard.string(forKey: Pref.displayMode) ?? "notch"
        lastDisplayMode = mode
        let screens: [NSScreen]
        switch mode {
        case "all": screens = NSScreen.screens
        case "main": screens = NSScreen.screens.first.map { [$0] } ?? []
        default:
            if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) { screens = [notched] }
            else { screens = NSScreen.screens.first.map { [$0] } ?? [] }
        }
        controllers = screens.map { NotchWindowController(screen: $0) }
        checkFullscreen()
    }

    /// Oculta el notch si una app ocupa toda la pantalla (vídeo, juego, presentación).
    @objc private func checkFullscreen() {
        let hide = UserDefaults.standard.bool(forKey: Pref.hideInFullscreen)
        // Al cambiar de Space la lista de ventanas tarda un instante en asentarse.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
            let myPID = ProcessInfo.processInfo.processIdentifier
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            for c in self.controllers {
                // CGWindow usa origen arriba-izquierda: convertimos el marco de la pantalla.
                let f = c.screen.frame
                let cgFrame = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
                let full = windows.contains { w in
                    guard (w[kCGWindowLayer as String] as? Int) == 0,
                          (w[kCGWindowOwnerPID as String] as? Int32) != myPID,
                          let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
                    let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
                    return abs(r.minX - cgFrame.minX) < 1 && abs(r.minY - cgFrame.minY) < 1 &&
                        abs(r.width - cgFrame.width) < 1 && abs(r.height - cgFrame.height) < 1
                }
                c.setHiddenForFullscreen(hide && full)
            }
        }
    }

    // MARK: Barra de menús

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Muesca")
        let menu = NSMenu()
        menu.addItem(withTitle: "Abrir notch  (⌥⌘N)", action: #selector(toggleNotch), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Portapapeles  (⌥⌘V)", action: #selector(openClipboard), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Bandeja", action: #selector(openShelf), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Mini reproductor  (⌥⌘M)", action: #selector(showMini), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Ocultar este icono", action: #selector(hideMenuBarIcon), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Salir de Muesca", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        // `isVisible` además recuerda la posición del icono si el usuario lo movió con ⌘.
        appliedMenuBarIcon = UserDefaults.standard.bool(forKey: Pref.showMenuBarIcon)
        item.isVisible = appliedMenuBarIcon
        statusItem = item
    }

    @objc func hideMenuBarIcon() {
        UserDefaults.standard.set(false, forKey: Pref.showMenuBarIcon)
        let a = NSAlert()
        a.messageText = "Icono de Muesca oculto"
        a.informativeText = "Para recuperarlo: abre Ajustes desde el engranaje del notch o vuelve a abrir Muesca (Spotlight o Finder), y activa «Mostrar icono en la barra de menús»."
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    @objc func toggleNotch() { primary?.toggle() }
    @objc func openClipboard() { primary?.toggle(tab: .clipboard) }
    @objc func openShelf() { primary?.open(tab: .shelf) }
    @objc func showMini() { MiniPlayer.shared.isOpen ? MiniPlayer.shared.show() : MiniPlayer.shared.openFromNowPlaying() }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Ajustes de Muesca"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Atajos globales

    private func registerHotKeys() {
        let cmdOpt = cmdKey | optionKey
        HotKeys.shared.register(keyCode: kVK_ANSI_N, modifiers: cmdOpt) { [weak self] in self?.toggleNotch() }
        HotKeys.shared.register(keyCode: kVK_ANSI_V, modifiers: cmdOpt) { [weak self] in self?.openClipboard() }
        HotKeys.shared.register(keyCode: kVK_ANSI_K, modifiers: cmdOpt) { [weak self] in self?.primary?.toggle(tab: .ai) }
        HotKeys.shared.register(keyCode: kVK_ANSI_T, modifiers: cmdOpt) { [weak self] in self?.primary?.toggle(tab: .translate) }
        HotKeys.shared.register(keyCode: kVK_Space, modifiers: cmdOpt) { NowPlayingService.shared.togglePlay() }
        HotKeys.shared.register(keyCode: kVK_ANSI_M, modifiers: cmdOpt) {
            MiniPlayer.shared.toggleFromShortcut()
        }
    }
}

enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
