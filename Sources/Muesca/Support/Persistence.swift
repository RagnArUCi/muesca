import Foundation
import AppKit

/// Guarda modelos Codable como JSON en ~/Library/Application Support/Muesca.
/// Escritura diferida (0,5 s) para no tocar disco en cada pulsación de tecla.
enum Store {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Muesca", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name + ".json") }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static var pending: [String: DispatchWorkItem] = [:]

    static func save<T: Encodable>(_ value: T, to name: String, immediately: Bool = false) {
        pending[name]?.cancel()
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url(name), options: .atomic)
            }
        }
        pending[name] = work
        if immediately { work.perform() } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    /// Fuerza las escrituras pendientes (al salir de la app).
    static func flush() {
        for (_, w) in pending where !w.isCancelled { w.perform() }
        pending.removeAll()
    }
}

/// Claves de ajustes compartidas por @AppStorage y los servicios.
enum Pref {
    static let hoverDelay = "hoverDelay"
    static let haptics = "haptics"
    static let hideInFullscreen = "hideInFullscreen"
    static let displayMode = "displayMode"           // "notch" | "main" | "all"
    static let musicActivity = "musicActivity"
    static let artworkBackground = "artworkBackground"
    static let clipboardLimit = "clipboardLimit"
    static let clipboardClearOnQuit = "clipboardClearOnQuit"
    static let hiddenTabs = "hiddenTabs"
    static let rememberTab = "rememberTab"
    static let lastTab = "lastTab"
    static let use24h = "use24h"
    static let aiModel = "aiModel"
    static let aiSystemPrompt = "aiSystemPrompt"
    static let translateTarget = "translateTarget"
    static let batteryActivity = "batteryActivity"
    static let waterGoal = "waterGoal"
    static let waterSize = "waterSize"
    static let pomodoroFocus = "pomodoroFocus"
    static let pomodoroShort = "pomodoroShort"
    static let pomodoroLong = "pomodoroLong"
    static let showCalendar = "showCalendar"
    static let webHome = "webHome"
    static let showMenuBarIcon = "showMenuBarIcon"
    static let miniAdBlock = "miniAdBlock"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            hoverDelay: 0.12,
            haptics: true,
            hideInFullscreen: true,
            displayMode: "notch",
            musicActivity: true,
            artworkBackground: false,   // negro puro: da la sensación de que el notch físico se expande
            clipboardLimit: 200,
            clipboardClearOnQuit: false,
            hiddenTabs: "",
            rememberTab: true,
            use24h: true,
            aiModel: "claude-opus-5-5",
            aiSystemPrompt: "Eres un asistente breve que vive en el notch del Mac. Responde en español, en pocas líneas, salvo que te pidan más.",
            translateTarget: "es",
            batteryActivity: true,
            waterGoal: 8,
            waterSize: 250,
            pomodoroFocus: 25,
            pomodoroShort: 5,
            pomodoroLong: 15,
            showCalendar: true,
            webHome: "https://www.google.com",
            showMenuBarIcon: true,
            miniAdBlock: true,
        ])
    }
}

/// Retroalimentación háptica del trackpad (respeta el ajuste).
func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
    guard UserDefaults.standard.bool(forKey: Pref.haptics) else { return }
    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}

extension TimeInterval {
    /// 0:42, 3:07, 1:02:03
    var clock: String {
        let t = Int(self.rounded(.down))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
