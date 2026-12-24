import SwiftUI
import EventKit

struct HomeView: View {
    @ObservedObject var vm: NotchViewModel
    @AppStorage(Pref.showCalendar) var showCalendar = true

    var body: some View {
        HStack(spacing: 10) {
            MusicPlayerView()
                .frame(width: showCalendar ? 400 : nil)
            if showCalendar {
                CalendarCard()
            }
        }
    }
}

struct MusicPlayerView: View {
    @ObservedObject var np = NowPlayingService.shared
    @Local private var scrubbing: Double?

    var body: some View {
        Card(padding: 12) {
            if !np.hasMedia {
                EmptyState(symbol: np.available ? "music.note" : "exclamationmark.triangle",
                           title: np.available ? "No suena nada" : "Lector de música no disponible",
                           subtitle: np.available ? "Pon música en Spotify, Música, YouTube o cualquier web y aparecerá aquí al instante." : "No se pudo iniciar el puente de MediaRemote.")
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ArtworkView(size: 108, radius: 14)
                        .shadow(color: Color(nsColor: np.accent).opacity(0.45), radius: 14, y: 4)
                        .onTapGesture { np.openSourceApp() }
                        .help("Abrir \(np.appName ?? "reproductor")")
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            if let icon = np.appIcon {
                                Image(nsImage: icon).resizable().frame(width: 13, height: 13)
                            }
                            Text(np.appName ?? "").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                            Spacer()
                            WaveformView(color: Color(nsColor: np.accent), playing: np.isPlaying).frame(width: 22, height: 14)
                        }
                        Text(np.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        Text([np.artist, np.album].filter { !$0.isEmpty }.joined(separator: " — "))
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        Spacer(minLength: 2)
                        progress
                        controls
                    }
                }
            }
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let elapsed = scrubbing ?? np.elapsed(at: ctx.date)
            let dur = max(np.duration, 1)
            VStack(spacing: 3) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(Color(nsColor: np.accent))
                            .frame(width: max(0, min(1, elapsed / dur)) * g.size.width)
                    }
                    .frame(height: scrubbing == nil ? 4 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in scrubbing = max(0, min(1, v.location.x / g.size.width)) * dur }
                        .onEnded { _ in if let s = scrubbing { np.seek(to: s) }; scrubbing = nil })
                }
                .frame(height: 10)
                .opacity(np.duration > 0 ? 1 : 0.3)
                HStack {
                    Text(elapsed.clock)
                    Spacer()
                    Text(np.duration > 0 ? "-" + (np.duration - elapsed).clock : "")
                }
                .font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    @ObservedObject var mini = MiniPlayer.shared

    private var controls: some View {
        VStack(spacing: 2) {
            ZStack {
                HStack(spacing: 18) {
                    IconButton(symbol: "backward.fill", size: 15, help: "Anterior") { np.previous() }
                    IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 20, help: "Reproducir/pausar") { np.togglePlay() }
                    IconButton(symbol: "forward.fill", size: 15, help: "Siguiente") { np.next() }
                }
                // Vídeo en el navegador → se puede sacar a la minipantalla.
                // "Mini" carga en la minipantalla lo que suena en el navegador (también si
                // el mini ya está abierto: así se cambia de vídeo). "Ver mini" lo trae al
                // frente si quedó detrás de otras ventanas.
                if YouTubeService.isBrowser(np.bundleID) || mini.isOpen {
                    HStack(spacing: 6) {
                        Spacer()
                        if YouTubeService.isBrowser(np.bundleID) {
                            MiniPill(symbol: "pip.enter", text: mini.isOpen ? "Poner en mini" : "Mini", loading: mini.loading,
                                     help: "Ver este vídeo en la minipantalla bajo el notch (⌥⌘M)") { mini.openFromNowPlaying() }
                        }
                        if mini.isOpen {
                            MiniPill(symbol: "macwindow.on.rectangle", text: "Ver mini", loading: false,
                                     help: "Traer la minipantalla al frente") { mini.show() }
                        }
                    }
                }
            }
            if let m = mini.message {
                Text(m).font(.system(size: 9.5)).foregroundStyle(.orange).lineLimit(2).multilineTextAlignment(.center)
            }
        }
    }
}

struct CalendarCard: View {
    @ObservedObject var cal = CalendarService.shared
    @AppStorage(Pref.use24h) var use24h = true

    var body: some View {
        Card(padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Date(), format: .dateTime.weekday(.wide)).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red).textCase(.uppercase)
                    Text(Date(), format: .dateTime.day().month(.wide)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    TimelineView(.everyMinute) { _ in
                        Text(Date(), format: use24h ? .dateTime.hour(.twoDigits(amPM: .omitted)).minute() : .dateTime.hour().minute())
                            .font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                }
                if !cal.eventsGranted {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "calendar").font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
                        Text(cal.eventsAccess == .denied ? "Acceso al calendario denegado" : "Ver tus eventos de hoy")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        Button(cal.eventsAccess == .denied ? "Abrir Privacidad" : "Permitir acceso") {
                            if cal.eventsAccess == .denied { CalendarService.openPrivacy("Privacy_Calendars") } else { cal.requestEvents() }
                        }
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
                    Spacer()
                } else if cal.events.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: "Sin eventos", subtitle: "Nada más en la agenda hoy ni mañana.")
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(cal.events, id: \.eventIdentifier) { e in
                                Button { cal.open(e) } label: { EventRow(event: e, use24h: use24h) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { cal.refresh() }
    }
}

struct EventRow: View {
    let event: EKEvent
    let use24h: Bool
    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(Color(cgColor: event.calendar.cgColor)).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "Sin título").font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Text(timeText).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            if event.startDate <= Date() && event.endDate > Date() {
                Text("Ahora").font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.green.opacity(0.3), in: Capsule())
            }
        }
        .contentShape(Rectangle())
    }
    private var timeText: String {
        let cal = Calendar.current
        let day = cal.isDateInToday(event.startDate) ? "" : "Mañana · "
        if event.isAllDay { return day + "Todo el día" }
        let f = DateFormatter(); f.dateFormat = use24h ? "HH:mm" : "h:mm a"
        return day + f.string(from: event.startDate) + " – " + f.string(from: event.endDate)
    }
}

/// Botón cápsula del reproductor del notch para el mini.
struct MiniPill: View {
    let symbol: String
    let text: String
    let loading: Bool
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if loading { ProgressView().controlSize(.mini) } else { Image(systemName: symbol) }
                Text(text)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
