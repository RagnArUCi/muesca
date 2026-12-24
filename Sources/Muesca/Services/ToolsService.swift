import Foundation
import AppKit
import Combine

/// Temporizador / Pomodoro / cronómetro, agua y "días que faltan".
/// Un solo reloj de 1 s que solo corre mientras algo está en marcha.
final class ToolsService: ObservableObject {
    static let shared = ToolsService()

    enum Mode: String, Codable { case countdown, pomodoro, stopwatch }
    enum Phase: String, Codable { case focus, shortBreak, longBreak
        var label: String { self == .focus ? "Enfoque" : self == .shortBreak ? "Descanso" : "Descanso largo" }
    }

    // Temporizador
    @Published var mode: Mode = .countdown
    @Published private(set) var running = false
    @Published private(set) var endDate: Date?
    @Published private(set) var remainingWhenPaused: TimeInterval = 0
    @Published var countdownLength: TimeInterval = 5 * 60
    @Published private(set) var phase: Phase = .focus
    @Published private(set) var pomodoroCount = 0
    @Published private(set) var stopwatchStart: Date?
    @Published private(set) var stopwatchAccum: TimeInterval = 0
    @Published private(set) var laps: [TimeInterval] = []
    @Published var finishedBanner: String?

    // Agua
    @Published private(set) var waterToday: Int = 0
    private var waterDay = ""

    // Días que faltan
    struct DayCounter: Identifiable, Codable, Equatable { var id = UUID(); var title: String; var date: Date }
    @Published var counters: [DayCounter] { didSet { Store.save(counters, to: "counters") } }

    private var ticker: Timer?

    init() {
        counters = Store.load([DayCounter].self, from: "counters") ?? []
        let d = UserDefaults.standard
        waterDay = d.string(forKey: "waterDay") ?? ""
        waterToday = waterDay == Self.today() ? d.integer(forKey: "waterToday") : 0
    }

    var isActive: Bool { running || (mode == .stopwatch && stopwatchAccum > 0) || (endDate == nil && remainingWhenPaused > 0) }

    func remaining(at now: Date = Date()) -> TimeInterval {
        if let e = endDate { return max(0, e.timeIntervalSince(now)) }
        return remainingWhenPaused
    }

    func stopwatchElapsed(at now: Date = Date()) -> TimeInterval {
        stopwatchAccum + (stopwatchStart.map { now.timeIntervalSince($0) } ?? 0)
    }

    var phaseLength: TimeInterval {
        let d = UserDefaults.standard
        switch phase {
        case .focus: return Double(d.integer(forKey: Pref.pomodoroFocus)) * 60
        case .shortBreak: return Double(d.integer(forKey: Pref.pomodoroShort)) * 60
        case .longBreak: return Double(d.integer(forKey: Pref.pomodoroLong)) * 60
        }
    }

    /// Texto corto para la actividad en vivo del notch plegado.
    var liveLabel: String? {
        guard running else { return nil }
        switch mode {
        case .stopwatch: return stopwatchElapsed().clock
        default: return remaining().clock
        }
    }

    // MARK: Control

    func start() {
        switch mode {
        case .stopwatch:
            stopwatchStart = Date()
        case .countdown, .pomodoro:
            let len = remainingWhenPaused > 0 ? remainingWhenPaused : (mode == .pomodoro ? phaseLength : countdownLength)
            endDate = Date().addingTimeInterval(len)
            remainingWhenPaused = 0
        }
        running = true
        startTicker()
    }

    func pause() {
        switch mode {
        case .stopwatch:
            stopwatchAccum = stopwatchElapsed()
            stopwatchStart = nil
        default:
            remainingWhenPaused = remaining()
            endDate = nil
        }
        running = false
        stopTicker()
    }

    func reset() {
        running = false
        endDate = nil
        remainingWhenPaused = 0
        stopwatchStart = nil
        stopwatchAccum = 0
        laps = []
        if mode == .pomodoro { phase = .focus }
        stopTicker()
    }

    func lap() { laps.insert(stopwatchElapsed(), at: 0) }

    func skipPhase() { advancePhase(); if running { endDate = Date().addingTimeInterval(phaseLength) } }

    private func advancePhase() {
        if phase == .focus {
            pomodoroCount += 1
            phase = pomodoroCount % 4 == 0 ? .longBreak : .shortBreak
        } else {
            phase = .focus
        }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func stopTicker() { ticker?.invalidate(); ticker = nil }

    private func tick() {
        objectWillChange.send()
        guard mode != .stopwatch, let e = endDate, e <= Date() else { return }
        NSSound(named: "Glass")?.play()
        haptic(.levelChange)
        if mode == .pomodoro {
            let ended = phase
            advancePhase()
            finishedBanner = ended == .focus ? "¡Enfoque terminado! Toca descansar." : "Descanso terminado. ¡A por ello!"
            endDate = Date().addingTimeInterval(phaseLength)  // encadena la siguiente fase
        } else {
            finishedBanner = "¡Tiempo!"
            running = false
            endDate = nil
            stopTicker()
        }
        NotificationCenter.default.post(name: .muescaAttention, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.finishedBanner = nil }
    }

    // MARK: Agua

    func drink(_ delta: Int = 1) {
        if waterDay != Self.today() { waterDay = Self.today(); waterToday = 0 }
        waterToday = max(0, waterToday + delta)
        UserDefaults.standard.set(waterToday, forKey: "waterToday")
        UserDefaults.standard.set(waterDay, forKey: "waterDay")
        if delta > 0 { haptic(.generic) }
    }

    static func today() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
    }

    static func daysUntil(_ d: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
    }
}

extension Notification.Name {
    /// Algo quiere que el notch se abra solo un momento (fin de temporizador, etc.).
    static let muescaAttention = Notification.Name("muescaAttention")
}
