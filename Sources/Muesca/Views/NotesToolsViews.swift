import SwiftUI
import AppKit

// MARK: Notas y fragmentos

struct NotesView: View {
    @ObservedObject var notes = NotesService.shared
    @Local private var section = 0
    @Local private var current: UUID?
    @Local private var draft = ""
    @Local private var snippetQuery = ""
    @Local private var editing: Snippet?

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 6) {
                Picker("", selection: $section) {
                    Text("Notas").tag(0)
                    Text("Fragmentos").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                if section == 0 { noteList } else { snippetGroups }
            }
            .frame(width: 190)

            if section == 0 { editor } else { snippetList }
        }
        .onAppear { select(notes.notes.first?.id) }
        .sheet(item: $editing) { s in SnippetEditor(snippet: s) { editing = nil } }
    }

    private func select(_ id: UUID?) {
        current = id
        draft = notes.notes.first { $0.id == id }?.text ?? ""
    }

    private var noteList: some View {
        VStack(spacing: 4) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 3) {
                    ForEach(notes.notes) { n in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                Text(n.updated, format: .relative(presentation: .named)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                            }
                            Spacer()
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(current == n.id ? 0.14 : 0.04)))
                        .contentShape(Rectangle())
                        .onTapGesture { select(n.id) }
                        .contextMenu { Button("Eliminar nota") { notes.delete(n.id); select(notes.notes.first?.id) } }
                    }
                }
            }
            SmallButton("Nueva nota", "square.and.pencil") { select(notes.newNote().id) }
        }
    }

    private var editor: some View {
        Card(padding: 6) {
            VStack(alignment: .leading, spacing: 4) {
                TextEditor(text: $draft)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .onChange(of: draft) { _, v in if let c = current { notes.update(c, text: v) } }
                Text("Se guarda solo · \(draft.count) caracteres")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    @Local private var group: String?

    private var snippetGroups: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                groupRow(nil, "Todos")
                ForEach(notes.groups, id: \.self) { g in groupRow(g, g) }
            }
        }
    }

    private func groupRow(_ g: String?, _ title: String) -> some View {
        HStack {
            Image(systemName: g == nil ? "tray.2" : "folder").font(.system(size: 10))
            Text(title).font(.system(size: 11.5))
            Spacer()
            Text("\(notes.snippets.filter { g == nil || $0.group == g }.count)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(group == g ? 0.14 : 0.04)))
        .contentShape(Rectangle())
        .onTapGesture { group = g }
    }

    private var snippetList: some View {
        VStack(spacing: 6) {
            HStack {
                DarkField(placeholder: "Filtrar fragmentos…", text: $snippetQuery)
                SmallButton("Nuevo", "plus") { editing = Snippet(title: "", content: "", group: group ?? "General") }
            }
            let list = notes.snippets.filter {
                (group == nil || $0.group == group) &&
                (snippetQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(snippetQuery) || $0.content.localizedCaseInsensitiveContains(snippetQuery))
            }
            if list.isEmpty {
                EmptyState(symbol: "text.badge.plus", title: "Sin fragmentos", subtitle: "Guarda textos que repites (firmas, respuestas, direcciones) y cópialos con un clic.")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(list) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title.isEmpty ? "Sin título" : s.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                Text(s.content).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                            .padding(7)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.07)))
                            .contentShape(Rectangle())
                            .onTapGesture { ClipboardService.shared.copyText(s.content); haptic(.generic) }
                            .onDrag { NSItemProvider(object: s.content as NSString) }
                            .help("Clic para copiar · arrastra para soltarlo donde quieras")
                            .contextMenu {
                                Button("Copiar") { ClipboardService.shared.copyText(s.content) }
                                Button("Editar") { editing = s }
                                Button("Eliminar") { notes.snippets.removeAll { $0.id == s.id } }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SnippetEditor: View {
    @Local var snippet: Snippet
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fragmento").font(.headline)
            TextField("Título", text: $snippet.title)
            TextField("Grupo", text: $snippet.group)
            TextEditor(text: $snippet.content).frame(height: 110).border(.gray.opacity(0.3))
            HStack {
                Spacer()
                Button("Cancelar", action: done)
                Button("Guardar") {
                    let ns = NotesService.shared
                    if let i = ns.snippets.firstIndex(where: { $0.id == snippet.id }) { ns.snippets[i] = snippet } else { ns.snippets.append(snippet) }
                    done()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 360)
    }
}

// MARK: Herramientas

struct ToolsView: View {
    @ObservedObject var t = ToolsService.shared
    @AppStorage(Pref.waterGoal) var waterGoal = 8
    @AppStorage(Pref.waterSize) var waterSize = 250
    @Local private var newCounterTitle = ""
    @Local private var newCounterDate = Date().addingTimeInterval(86400 * 7)
    @Local private var addingCounter = false

    var body: some View {
        HStack(spacing: 10) {
            timerCard.frame(width: 300)
            waterCard.frame(width: 150)
            countersCard
        }
    }

    private var timerCard: some View {
        Card(padding: 10) {
            VStack(spacing: 8) {
                Picker("", selection: Binding(get: { t.mode }, set: { if !t.running { t.reset(); t.mode = $0 } })) {
                    Text("Temporizador").tag(ToolsService.Mode.countdown)
                    Text("Pomodoro").tag(ToolsService.Mode.pomodoro)
                    Text("Cronómetro").tag(ToolsService.Mode.stopwatch)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)

                TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                    VStack(spacing: 2) {
                        if t.mode == .pomodoro {
                            Text("\(t.phase.label) · ciclo \(t.pomodoroCount % 4 + 1)/4").font(.system(size: 10)).foregroundStyle(.orange)
                        }
                        Text(display(ctx.date))
                            .font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                if t.mode == .countdown && !t.running && t.remaining() == 0 {
                    HStack(spacing: 5) {
                        ForEach([1, 5, 10, 15, 25, 45], id: \.self) { m in
                            Button("\(m)m") { t.countdownLength = Double(m * 60) }
                                .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Capsule().fill(.white.opacity(t.countdownLength == Double(m * 60) ? 0.25 : 0.08)))
                        }
                    }
                }
                HStack(spacing: 14) {
                    IconButton(symbol: "arrow.counterclockwise", size: 13, help: "Reiniciar") { t.reset() }
                    IconButton(symbol: t.running ? "pause.fill" : "play.fill", size: 18, tint: .orange, help: "Iniciar/pausar") {
                        t.running ? t.pause() : t.start()
                    }
                    if t.mode == .stopwatch {
                        IconButton(symbol: "flag.fill", size: 13, help: "Vuelta") { t.lap() }.disabled(!t.running)
                    } else if t.mode == .pomodoro {
                        IconButton(symbol: "forward.end.fill", size: 13, help: "Saltar fase") { t.skipPhase() }
                    } else {
                        IconButton(symbol: "plus", size: 13, help: "+1 minuto") { t.countdownLength += 60 }.disabled(t.running)
                    }
                }
                if t.mode == .stopwatch && !t.laps.isEmpty {
                    ScrollView(showsIndicators: false) {
                        ForEach(Array(t.laps.enumerated()), id: \.offset) { i, l in
                            HStack { Text("Vuelta \(t.laps.count - i)"); Spacer(); Text(l.clock).monospacedDigit() }
                                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
            }
        }
    }

    private func display(_ now: Date) -> String {
        switch t.mode {
        case .stopwatch:
            let e = t.stopwatchElapsed(at: now)
            return e.clock + String(format: ".%d", Int((e * 10).truncatingRemainder(dividingBy: 10)))
        case .pomodoro:
            return (t.running || t.remaining(at: now) > 0 ? t.remaining(at: now) : t.phaseLength).clock
        case .countdown:
            return (t.running || t.remaining(at: now) > 0 ? t.remaining(at: now) : t.countdownLength).clock
        }
    }

    private var waterCard: some View {
        Card(padding: 10) {
            VStack(spacing: 6) {
                Text("Agua").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                ZStack {
                    Circle().stroke(.white.opacity(0.12), lineWidth: 7)
                    Circle().trim(from: 0, to: min(1, Double(t.waterToday) / Double(max(waterGoal, 1))))
                        .stroke(Color.cyan, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.spring, value: t.waterToday)
                    VStack(spacing: 0) {
                        Text("\(t.waterToday)/\(waterGoal)").font(.system(size: 17, weight: .bold, design: .rounded))
                        Text("\(t.waterToday * waterSize) ml").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(width: 92, height: 92)
                HStack(spacing: 10) {
                    IconButton(symbol: "minus", size: 11) { t.drink(-1) }
                    IconButton(symbol: "drop.fill", size: 15, tint: .cyan, help: "Beber un vaso") { t.drink(1) }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var countersCard: some View {
        Card(padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Días que faltan").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button { addingCounter.toggle() } label: { Image(systemName: addingCounter ? "xmark" : "plus") }.buttonStyle(.plain)
                }
                if addingCounter {
                    DarkField(placeholder: "Vacaciones, cumpleaños…", text: $newCounterTitle)
                    HStack {
                        DatePicker("", selection: $newCounterDate, displayedComponents: .date).labelsHidden().controlSize(.small)
                        Button("Añadir") {
                            guard !newCounterTitle.isEmpty else { return }
                            t.counters.append(.init(title: newCounterTitle, date: newCounterDate))
                            t.counters.sort { $0.date < $1.date }
                            newCounterTitle = ""; addingCounter = false
                        }
                        .controlSize(.small)
                    }
                } else if t.counters.isEmpty {
                    EmptyState(symbol: "calendar.badge.clock", title: "Sin cuentas atrás", subtitle: "Añade una fecha importante.")
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(t.counters) { c in
                                let d = ToolsService.daysUntil(c.date)
                                HStack {
                                    Text(c.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(d == 0 ? "¡Hoy!" : d > 0 ? "\(d) días" : "hace \(-d) d")
                                        .font(.system(size: 12, weight: .bold, design: .rounded))
                                        .foregroundStyle(d < 0 ? .red : d <= 3 ? .orange : .green)
                                }
                                .padding(6).background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.05)))
                                .contextMenu { Button("Eliminar") { t.counters.removeAll { $0.id == c.id } } }
                            }
                        }
                    }
                }
            }
        }
    }
}
