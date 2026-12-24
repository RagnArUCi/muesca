import Foundation
import AppKit
import ScriptingBridge

/// Averigua qué vídeo de YouTube está sonando en el navegador.
///
/// MediaRemote da título, tiempo y navegador, pero no la URL. La URL se pide al
/// navegador por Apple Events (ScriptingBridge) (la primera vez macOS pregunta "Muesca quiere
/// controlar Brave/Chrome/Safari"). Se elige la pestaña de YouTube cuyo título
/// contiene el título que está sonando; si ninguna coincide, la primera de YouTube.
enum YouTubeService {
    static let chromium: Set<String> = [
        "com.brave.Browser", "com.google.Chrome", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "company.thebrowser.Browser", "com.google.Chrome.canary", "com.brave.Browser.beta",
    ]
    static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]

    static func isBrowser(_ bundle: String?) -> Bool {
        guard let b = bundle else { return false }
        return chromium.contains(b) || safari.contains(b)
    }

    enum Failure: Error { case notBrowser, permission(String), noVideo }

    struct Found {
        let url: String
        let pid: pid_t
    }

    /// Una pestaña de YouTube de una instancia concreta del navegador.
    private struct Tab { let pid: pid_t; let title: String; let url: String }

    /// Busca el vídeo en un hilo de fondo (Apple Events bloquean) y responde en el principal.
    ///
    /// Se pregunta a CADA proceso del navegador por su PID (ScriptingBridge), no por
    /// nombre: con `tell application id "com.brave.Browser"` macOS elige una sola
    /// instancia, y si hay otra abierta (p. ej. un Brave lanzado por Playwright o una
    /// herramienta de pruebas) contesta esa y "no hay pestaña de YouTube" (2026-12-16).
    static func findCurrentVideo(bundle: String?, title: String, completion: @escaping (Result<Found, Failure>) -> Void) {
        guard let bundle, isBrowser(bundle) else { completion(.failure(.notBrowser)); return }
        DispatchQueue.global(qos: .userInitiated).async {
            var tabs: [Tab] = []
            var lastError: String?
            var log = "bundle: \(bundle)\ntitle: \(title)\n"
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
                let pid = app.processIdentifier
                let (found, err) = youtubeTabs(pid: pid, bundle: bundle)
                log += "pid \(pid): \(found.count) pestañas YouTube\(err.map { ", error: \($0)" } ?? "")\n"
                found.forEach { log += "  \($0.title)\t\($0.url)\n" }
                tabs += found
                if let err { lastError = err }
            }
            try? log.write(to: Store.directory.appendingPathComponent("youtube-lookup.txt"), atomically: true, encoding: .utf8)
            let t = title.lowercased().trimmingCharacters(in: .whitespaces)
            let pick = tabs.first { !t.isEmpty && $0.title.lowercased().contains(t) } ?? tabs.first
            let result: Result<Found, Failure>
            if let pick, videoID(from: pick.url) != nil { result = .success(Found(url: pick.url, pid: pick.pid)) }
            else if tabs.isEmpty, let lastError { result = .failure(.permission(lastError)) }
            else { result = .failure(.noVideo) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func isYouTube(_ u: String) -> Bool {
        u.contains("youtube.com/watch") || u.contains("youtube.com/shorts/") || u.contains("youtu.be/") || u.contains("youtube.com/live/")
    }

    private static func titleKey(_ bundle: String) -> String { safari.contains(bundle) ? "name" : "title" }

    /// Lee las pestañas de una instancia. Devuelve el error de Apple Events solo si
    /// es de permiso (-1743), que es el único que el usuario puede arreglar.
    private static func youtubeTabs(pid: pid_t, bundle: String) -> ([Tab], String?) {
        guard let app = SBApplication(processIdentifier: pid) else { return ([], nil) }
        var out: [Tab] = []
        let windows = (app.value(forKey: "windows") as? SBElementArray) ?? SBElementArray()
        for case let w as SBObject in windows {
            guard let tabs = w.value(forKey: "tabs") as? SBElementArray else { continue }
            let urls = tabs.value(forKey: "URL") as? [Any] ?? []
            let titles = tabs.value(forKey: titleKey(bundle)) as? [Any] ?? []
            for (i, u) in urls.enumerated() {
                guard let url = u as? String, isYouTube(url) else { continue }
                out.append(Tab(pid: pid, title: (i < titles.count ? titles[i] as? String : nil) ?? "", url: url))
            }
        }
        if let e = app.lastError() as NSError?, e.code == -1743 { return (out, e.localizedDescription) }
        return (out, nil)
    }

    /// Pone `newURL` en la pestaña que tenía `oldURL` (en esa instancia) y, si se
    /// pide, trae el navegador al frente. Devuelve false si la pestaña ya no existe.
    static func replaceTab(pid: pid_t, bundle: String, oldURL: String, newURL: String, activate: Bool) -> Bool {
        guard let app = SBApplication(processIdentifier: pid),
              let windows = app.value(forKey: "windows") as? SBElementArray else { return false }
        for case let w as SBObject in windows {
            guard let tabs = w.value(forKey: "tabs") as? SBElementArray else { continue }
            for case let t as SBObject in tabs where (t.value(forKey: "URL") as? String) == oldURL {
                t.setValue(newURL, forKey: "URL")
                if activate { NSRunningApplication(processIdentifier: pid)?.activate() }
                return true
            }
        }
        return false
    }

    static func videoID(from s: String) -> String? {
        guard let u = URLComponents(string: s) else { return nil }
        if let v = u.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty { return v }
        let parts = u.path.split(separator: "/").map(String.init)
        if u.host?.contains("youtu.be") == true { return parts.first }
        if let i = parts.firstIndex(where: { $0 == "shorts" || $0 == "live" || $0 == "embed" }), i + 1 < parts.count { return parts[i + 1] }
        return nil
    }

    /// Abre la URL en el navegador por defecto en el segundo indicado.
    static func openInBrowser(id: String, at seconds: Double) {
        if let u = URL(string: "https://www.youtube.com/watch?v=\(id)&t=\(Int(seconds))s") { NSWorkspace.shared.open(u) }
    }

    static func openAutomationPrivacy() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) }
    }
}
