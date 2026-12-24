import Foundation
import AppKit
import Combine

/// Lo que está sonando en el Mac, venga de donde venga (Spotify, Música, Brave,
/// Safari, YouTube…). Lee de MediaRemote a través de perl + NowPlayingBridge.dylib
/// (ver Helper/NowPlayingBridge.m para el porqué).
final class NowPlayingService: ObservableObject {
    static let shared = NowPlayingService()

    @Published private(set) var title: String = ""
    @Published private(set) var artist: String = ""
    @Published private(set) var album: String = ""
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: NSColor = .systemPink
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var bundleID: String?
    @Published private(set) var available = true

    /// Posición conocida + instante en que se midió; la UI la extrapola sola
    /// (así la barra avanza fluida sin pedir datos cada segundo).
    private var elapsedAnchor: TimeInterval = 0
    private var anchorDate = Date()
    private var rate: Double = 0

    private var process: Process?
    private var stdinPipe: Pipe?
    private var buffer = Data()
    private var restarts = 0
    private var lastArtworkId: String?

    var hasMedia: Bool { !title.isEmpty }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard isPlaying, rate > 0 else { return min(elapsedAnchor, duration > 0 ? duration : .infinity) }
        let e = elapsedAnchor + date.timeIntervalSince(anchorDate) * rate
        return duration > 0 ? min(e, duration) : e
    }

    var appName: String? {
        guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var appIcon: NSImage? {
        guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    // MARK: Ciclo de vida del helper

    func start() {
        guard process == nil else { return }
        guard let dylib = Bundle.main.url(forResource: "NowPlayingBridge", withExtension: "dylib") else {
            available = false
            NSLog("Muesca: falta NowPlayingBridge.dylib en el bundle")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        let script = """
        use DynaLoader;
        my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $s = DynaLoader::dl_find_symbol($l, "muesca_run") or die "sin muesca_run";
        my $x = DynaLoader::dl_install_xsub("main::run", $s);
        &$x();
        """
        p.arguments = ["-e", script, dylib.path]
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.helperDied() }
        }
        do {
            try p.run()
            process = p
            stdinPipe = inp
        } catch {
            available = false
            NSLog("Muesca: no se pudo lanzar el helper de música: \(error)")
        }
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    private func helperDied() {
        process = nil
        // Reinicio con espera creciente; si muere 5 veces seguidas, nos rendimos.
        restarts += 1
        guard restarts <= 5 else { available = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(restarts) * 1.5) { [weak self] in self?.start() }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            handle(obj)
        }
    }

    private func handle(_ o: [String: Any]) {
        switch o["type"] as? String {
        case "ready":
            restarts = 0
            available = true
        case "np":
            apply(o)
        case "error":
            available = false
        default: break
        }
    }

    private func apply(_ o: [String: Any]) {
        let newTitle = (o["title"] as? String) ?? ""
        title = newTitle
        artist = (o["artist"] as? String) ?? ""
        album = (o["album"] as? String) ?? ""
        isPlaying = (o["playing"] as? Bool) ?? false
        duration = (o["duration"] as? Double) ?? 0
        bundleID = o["bundle"] as? String
        rate = (o["rate"] as? Double) ?? (isPlaying ? 1 : 0)
        if isPlaying && rate == 0 { rate = 1 }
        elapsedAnchor = (o["elapsed"] as? Double) ?? 0
        if let ts = o["timestamp"] as? Double, ts > 0 {
            anchorDate = Date(timeIntervalSince1970: ts)
        } else {
            anchorDate = Date()
        }

        let artId = o["artworkId"] as? String
        if let b64 = o["artwork"] as? String, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
            artwork = img
            accent = img.dominantColor ?? .systemPink
            lastArtworkId = artId
        } else if artId == nil {
            artwork = nil
            accent = .systemPink
            lastArtworkId = nil
        } else if artId != lastArtworkId {
            // Cambió la carátula pero el helper ya la había mandado antes (p. ej. tras
            // reiniciarse): se la pedimos de nuevo.
            send("refresh")
        }
        if newTitle.isEmpty { artwork = nil }
    }

    // MARK: Órdenes

    private func send(_ cmd: String) {
        guard let h = stdinPipe?.fileHandleForWriting else { return }
        try? h.write(contentsOf: Data((cmd + "\n").utf8))
    }

    func togglePlay() {
        // Respuesta optimista: la UI cambia al instante y MediaRemote confirma después.
        isPlaying.toggle()
        if isPlaying { anchorDate = Date(); rate = 1 } else { elapsedAnchor = elapsed(at: Date()) }
        send("toggle")
    }
    func next() { send("next") }
    func previous() { send("prev") }
    func seek(to t: TimeInterval) {
        elapsedAnchor = t
        anchorDate = Date()
        send("seek \(t)")
    }

    func openSourceApp() {
        guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}

extension NSImage {
    /// Color medio de la imagen (reducida a 1×1 px). Barato y suficiente para teñir
    /// la onda y el fondo como hace la "isla dinámica".
    var dominantColor: NSColor? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var c = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        // Que no quede ni negro ni gris apagado: la onda tiene que verse sobre el negro del notch.
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        c = NSColor(hue: h, saturation: max(s, 0.45), brightness: max(b, 0.85), alpha: 1)
        return c
    }
}
