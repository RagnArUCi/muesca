import AppKit
import SwiftUI
import Combine

/// Panel sin bordes que se coloca sobre el notch. Puede ser "key" (para escribir en
/// notas, buscador, IA…) sin activar la app: así no le roba el foco a lo que usas.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Un controlador por pantalla. Decide cuándo abrir/cerrar mirando el ratón con
/// monitores de eventos (globales + locales), nunca con sondeo.
final class NotchWindowController: NSObject {
    let screen: NSScreen
    let vm: NotchViewModel
    let panel: NotchPanel

    private var monitors: [Any] = []
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var dragChangeCount = NSPasteboard(name: .drag).changeCount
    private var mouseIsDown = false
    private var bag = Set<AnyCancellable>()
    private(set) var hiddenForFullscreen = false

    init(screen: NSScreen) {
        self.screen = screen
        self.vm = NotchViewModel(screen: screen)
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .mainMenu + 3        // por encima de la barra de menús
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none

        let root = NotchRootView(vm: vm, close: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        layout()
        panel.orderFrontRegardless()

        vm.$expanded.removeDuplicates().sink { [weak self] exp in
            self?.panel.ignoresMouseEvents = !exp
            if !exp { self?.panel.resignKey() }
        }.store(in: &bag)

        installMonitors()
    }

    deinit { teardown() }

    func teardown() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        panel.orderOut(nil)
    }

    func layout() {
        let s = vm.windowSize
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height), display: true)
    }

    // MARK: Geometría en coordenadas globales (origen abajo-izquierda)

    private func rect(for size: CGSize) -> NSRect {
        let f = screen.frame
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }

    /// Zona que abre por hover: el notch (o la píldora con actividad) + 4 px de holgura.
    private var hoverRect: NSRect { rect(for: vm.collapsedSize).insetBy(dx: -4, dy: -2) }
    /// Zona que abre al arrastrar un archivo: más generosa, como un imán.
    private var dragRect: NSRect { rect(for: CGSize(width: vm.notchSize.width + 260, height: vm.notchSize.height + 70)) }
    private var expandedRect: NSRect { rect(for: vm.expandedSize).insetBy(dx: -14, dy: -14) }

    // MARK: Eventos

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e, local: false) }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e, local: true); return e }) {
            monitors.append(l)
        }
    }

    private func handle(_ e: NSEvent, local: Bool) {
        guard !hiddenForFullscreen else { return }
        let p = NSEvent.mouseLocation
        // Solo nos importa el ratón en *esta* pantalla.
        guard screen.frame.insetBy(dx: -1, dy: -1).contains(p) || vm.expanded else { return }

        switch e.type {
        case .leftMouseDown:
            mouseIsDown = true
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            if vm.expanded && !local && !expandedRect.contains(p) && !vm.pinned { close() }
        case .rightMouseDown:
            if vm.expanded && !local && !expandedRect.contains(p) && !vm.pinned { close() }
        case .leftMouseUp:
            mouseIsDown = false
            if vm.dragActive {
                vm.dragActive = false
                scheduleCloseIfOutside(p)
            }
        case .leftMouseDragged:
            // ¿Arrastre de verdad (archivo/texto) o solo mover una ventana? El
            // pasteboard de arrastre cambia solo en el primer caso.
            let dragging = NSPasteboard(name: .drag).changeCount != dragChangeCount
            if dragging && dragRect.contains(p) {
                if !vm.dragActive { vm.dragActive = true }
                if !vm.expanded {
                    if vm.tab != .shelf { vm.tab = .shelf }
                    open()
                }
                closeWork?.cancel()
            } else if dragging && vm.expanded && !expandedRect.contains(p) && vm.dragActive {
                scheduleCloseIfOutside(p)
            }
        case .mouseMoved:
            if vm.expanded {
                if expandedRect.contains(p) { closeWork?.cancel() } else { scheduleCloseIfOutside(p) }
            } else if hoverRect.contains(p) {
                scheduleOpen()
            } else {
                openWork?.cancel(); openWork = nil
            }
        default: break
        }
    }

    private func scheduleOpen() {
        guard openWork == nil else { return }
        let delay = max(0, UserDefaults.standard.double(forKey: Pref.hoverDelay))
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.openWork = nil
            if self.hoverRect.contains(NSEvent.mouseLocation) { self.open() }
        }
        openWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func scheduleCloseIfOutside(_ p: NSPoint) {
        guard vm.expanded, !vm.pinned, closeWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.closeWork = nil
            if !self.expandedRect.contains(NSEvent.mouseLocation) && !self.vm.pinned && !self.vm.dragActive { self.close() }
        }
        closeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: w)
    }

    func open(tab: NotchTab? = nil) {
        openWork?.cancel(); openWork = nil
        closeWork?.cancel(); closeWork = nil
        if let tab { vm.tab = tab }
        guard !vm.expanded else { return }
        haptic()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { vm.expanded = true }
    }

    func close() {
        closeWork?.cancel(); closeWork = nil
        guard vm.expanded else { return }
        vm.pinned = false
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { vm.expanded = false }
    }

    func toggle(tab: NotchTab? = nil) {
        if vm.expanded && (tab == nil || tab == vm.tab) {
            close()
        } else {
            open(tab: tab)
            // Desde un atajo de teclado el usuario quiere escribir: tomamos el foco.
            panel.makeKey()
        }
    }

    /// Guarda un PNG de la propia ventana del notch (para depurar el diseño sin
    /// pedir permiso de grabación de pantalla). Sale en Application Support/Muesca.
    func snapshot() {
        guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let name = vm.expanded ? "snapshot-\(vm.tab.rawValue).png" : "snapshot-collapsed.png"
        try? rep.representation(using: .png, properties: [:])?.write(to: Store.directory.appendingPathComponent(name))
    }

    // MARK: Pantalla completa

    func setHiddenForFullscreen(_ hidden: Bool) {
        guard hidden != hiddenForFullscreen else { return }
        hiddenForFullscreen = hidden
        if hidden { close(); panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }
}
