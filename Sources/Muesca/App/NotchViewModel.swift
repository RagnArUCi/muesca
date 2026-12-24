import Foundation
import AppKit
import Combine

enum NotchTab: String, CaseIterable, Identifiable {
    case home, shelf, clipboard, notes, tools, translate, ai, mirror, apps, web
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .notes: return "note.text"
        case .tools: return "timer"
        case .translate: return "character.bubble.fill"
        case .ai: return "sparkles"
        case .mirror: return "camera.fill"
        case .apps: return "square.grid.2x2.fill"
        case .web: return "globe"
        }
    }
    var title: String {
        switch self {
        case .home: return "Inicio"
        case .shelf: return "Bandeja"
        case .clipboard: return "Portapapeles"
        case .notes: return "Notas"
        case .tools: return "Herramientas"
        case .translate: return "Traductor"
        case .ai: return "Asistente IA"
        case .mirror: return "Espejo"
        case .apps: return "Apps"
        case .web: return "Web"
        }
    }
}

/// Estado de un notch (uno por pantalla).
final class NotchViewModel: ObservableObject {
    @Published var expanded = false
    @Published var tab: NotchTab = .home {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: Pref.lastTab) }
    }
    @Published var pinned = false
    @Published var dragActive = false

    let notchSize: CGSize
    let hasPhysicalNotch: Bool

    /// Tamaño del notch desplegado (sin contar la sombra).
    let expandedSize = CGSize(width: 760, height: 290)
    /// Margen alrededor para que la sombra no se recorte.
    static let shadowPad: CGFloat = 24
    let topFlare: CGFloat = 8

    private var bag = Set<AnyCancellable>()

    init(screen: NSScreen) {
        var w: CGFloat = 200, h: CGFloat = 32
        var physical = false
        if screen.safeAreaInsets.top > 0,
           let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            w = screen.frame.width - l.width - r.width
            h = screen.safeAreaInsets.top
            physical = true
        } else {
            // Pantalla sin notch: dibujamos uno "falso" del alto de la barra de menús.
            let bar = screen.frame.maxY - screen.visibleFrame.maxY
            h = bar > 0 ? bar : 24
            w = 190
        }
        notchSize = CGSize(width: w, height: h)
        hasPhysicalNotch = physical
        if UserDefaults.standard.bool(forKey: Pref.rememberTab),
           let t = UserDefaults.standard.string(forKey: Pref.lastTab).flatMap(NotchTab.init) {
            tab = t
        }
        // Republicar cambios de los servicios que afectan al tamaño plegado.
        let np = NowPlayingService.shared, tools = ToolsService.shared, bat = BatteryService.shared
        np.$isPlaying.combineLatest(np.$title).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        tools.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        bat.$flash.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }

    // MARK: Actividades en vivo (notch plegado)

    enum Live { case none, music, timer, battery, banner(String) }

    var live: Live {
        if let b = ToolsService.shared.finishedBanner { return .banner(b) }
        if BatteryService.shared.flash { return .battery }
        let np = NowPlayingService.shared
        let musicOn = UserDefaults.standard.bool(forKey: Pref.musicActivity) && np.hasMedia && np.isPlaying
        if ToolsService.shared.running && !musicOn { return .timer }
        if musicOn { return .music }
        if ToolsService.shared.running { return .timer }
        return .none
    }

    /// Ancho de cada ala lateral cuando hay actividad.
    var wing: CGFloat {
        switch live {
        case .none: return 0
        case .banner: return 150
        case .timer: return 62
        default: return notchSize.height + 6
        }
    }

    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + 2 * topFlare + 2 * wing, height: notchSize.height + (wingHeightBoost))
    }

    private var wingHeightBoost: CGFloat {
        if case .banner = live { return 0 }
        return 0
    }

    var visibleSize: CGSize { expanded ? expandedSize : collapsedSize }

    var windowSize: CGSize {
        CGSize(width: expandedSize.width + 2 * Self.shadowPad, height: expandedSize.height + Self.shadowPad)
    }

    var visibleTabs: [NotchTab] {
        let hidden = Set((UserDefaults.standard.string(forKey: Pref.hiddenTabs) ?? "").split(separator: ",").map(String.init))
        return NotchTab.allCases.filter { !hidden.contains($0.rawValue) }
    }
}
