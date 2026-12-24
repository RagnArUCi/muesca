import Foundation
import EventKit
import Combine
import AppKit

/// Eventos de hoy/mañana y recordatorios pendientes (EventKit).
/// Pide permiso solo cuando el usuario abre la vista, nunca al arrancar.
final class CalendarService: ObservableObject {
    static let shared = CalendarService()
    private let store = EKEventStore()

    @Published private(set) var events: [EKEvent] = []
    @Published private(set) var reminders: [EKReminder] = []
    @Published private(set) var eventsAccess: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var remindersAccess: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)

    private var observing = false

    var eventsGranted: Bool { eventsAccess == .fullAccess }
    var remindersGranted: Bool { remindersAccess == .fullAccess }

    func requestEvents() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.eventsAccess = EKEventStore.authorizationStatus(for: .event)
                self?.refresh()
            }
        }
    }

    func requestReminders() {
        store.requestFullAccessToReminders { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.remindersAccess = EKEventStore.authorizationStatus(for: .reminder)
                self?.refresh()
            }
        }
    }

    func refresh() {
        eventsAccess = EKEventStore.authorizationStatus(for: .event)
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder)
        if !observing && (eventsGranted || remindersGranted) {
            observing = true
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                self?.refresh()
            }
        }
        if eventsGranted {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 2, to: start)!
            let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            events = store.events(matching: pred)
                .filter { $0.endDate > Date() }   // ocultar los ya terminados
                .sorted { $0.startDate < $1.startDate }
        }
        if remindersGranted {
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            store.fetchReminders(matching: pred) { [weak self] r in
                let sorted = (r ?? []).sorted {
                    ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture)
                }
                DispatchQueue.main.async { self?.reminders = Array(sorted.prefix(30)) }
            }
        }
    }

    func complete(_ r: EKReminder) {
        r.isCompleted = true
        try? store.save(r, commit: true)
        haptic(.generic)
        refresh()
    }

    func addReminder(_ title: String) {
        guard remindersGranted, let cal = store.defaultCalendarForNewReminders() else { return }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = cal
        try? store.save(r, commit: true)
        refresh()
    }

    func open(_ e: EKEvent) {
        // ical:// abre Calendario en la fecha del evento.
        let ts = Int(e.startDate.timeIntervalSinceReferenceDate)
        if let u = URL(string: "ical://\(ts)") { NSWorkspace.shared.open(u) }
    }

    static func openPrivacy(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
}
