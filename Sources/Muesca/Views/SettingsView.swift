import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            TabsSettings().tabItem { Label("Pestañas", systemImage: "rectangle.3.group") }
            MusicSettings().tabItem { Label("Música", systemImage: "music.note") }
            ClipboardSettings().tabItem { Label("Portapapeles", systemImage: "doc.on.clipboard") }
            AISettings().tabItem { Label("IA", systemImage: "sparkles") }
            ShortcutsInfo().tabItem { Label("Atajos", systemImage: "keyboard") }
        }
        .padding(16)
        .frame(width: 560, height: 520)
    }
}

struct GeneralSettings: View {
    @AppStorage(Pref.hoverDelay) var hoverDelay = 0.12
    @AppStorage(Pref.haptics) var haptics = true
    @AppStorage(Pref.hideInFullscreen) var hideInFullscreen = true
    @AppStorage(Pref.displayMode) var displayMode = "notch"
    @AppStorage(Pref.rememberTab) var rememberTab = true
    @AppStorage(Pref.use24h) var use24h = true
    @AppStorage(Pref.batteryActivity) var batteryActivity = true
    @AppStorage(Pref.showCalendar) var showCalendar = true
    @AppStorage(Pref.showMenuBarIcon) var showMenuBarIcon = true
    @AppStorage(Pref.pomodoroFocus) var focus = 25
    @AppStorage(Pref.pomodoroShort) var short = 5
    @AppStorage(Pref.pomodoroLong) var long = 15
    @AppStorage(Pref.waterGoal) var waterGoal = 8
    @AppStorage(Pref.waterSize) var waterSize = 250
    @Local private var login = LoginItem.enabled
    @Local private var loginError: String?

    var body: some View {
        Form {
            Section("Arranque") {
                Toggle("Abrir Muesca al iniciar sesión", isOn: $login)
                    .onChange(of: login) { _, v in loginError = LoginItem.set(v); login = LoginItem.enabled }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Mostrar icono en la barra de menús", isOn: $showMenuBarIcon)
                if !showMenuBarIcon {
                    Text("Sin icono, los Ajustes se abren con el engranaje del notch o volviendo a abrir Muesca.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Notch") {
                Picker("Mostrar en", selection: $displayMode) {
                    Text("Pantalla con notch").tag("notch")
                    Text("Pantalla principal").tag("main")
                    Text("Todas las pantallas").tag("all")
                }
                HStack {
                    Text("Retardo al pasar el ratón")
                    Slider(value: $hoverDelay, in: 0...0.6)
                    Text("\(Int(hoverDelay * 1000)) ms").monospacedDigit().frame(width: 52)
                }
                Toggle("Vibración háptica del trackpad", isOn: $haptics)
                Toggle("Ocultar con apps a pantalla completa", isOn: $hideInFullscreen)
                Toggle("Recordar la última pestaña", isOn: $rememberTab)
                Toggle("Avisar al enchufar/desenchufar el cargador", isOn: $batteryActivity)
            }
            Section("Inicio") {
                Toggle("Mostrar calendario junto a la música", isOn: $showCalendar)
                Toggle("Reloj de 24 horas", isOn: $use24h)
            }
            Section("Herramientas") {
                Stepper("Pomodoro: enfoque \(focus) min", value: $focus, in: 5...90, step: 5)
                Stepper("Descanso corto \(short) min", value: $short, in: 1...30)
                Stepper("Descanso largo \(long) min", value: $long, in: 5...60, step: 5)
                Stepper("Objetivo de agua: \(waterGoal) vasos", value: $waterGoal, in: 1...20)
                Stepper("Vaso de \(waterSize) ml", value: $waterSize, in: 100...1000, step: 50)
            }
        }
        .formStyle(.grouped)
    }
}

struct TabsSettings: View {
    @AppStorage(Pref.hiddenTabs) var hidden = ""
    var body: some View {
        Form {
            Section("Pestañas visibles en el notch") {
                ForEach(NotchTab.allCases) { t in
                    Toggle(isOn: Binding(
                        get: { !hiddenSet.contains(t.rawValue) },
                        set: { on in
                            var s = hiddenSet
                            if on { s.remove(t.rawValue) } else if t != .home { s.insert(t.rawValue) }
                            hidden = s.sorted().joined(separator: ",")
                        })) {
                        Label(t.title, systemImage: t.icon)
                    }
                    .disabled(t == .home)
                }
            }
        }
        .formStyle(.grouped)
    }
    private var hiddenSet: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }
}

struct MusicSettings: View {
    @AppStorage(Pref.musicActivity) var activity = true
    @AppStorage(Pref.artworkBackground) var artBG = false
    @AppStorage(Pref.miniAdBlock) var adBlock = true
    @ObservedObject var np = NowPlayingService.shared
    var body: some View {
        Form {
            Section("Reproducción") {
                Toggle("Actividad en vivo en el notch (carátula + onda)", isOn: $activity)
                Toggle("Teñir el fondo con la carátula (por defecto: negro puro)", isOn: $artBG)
            }
            Section("Mini reproductor de YouTube") {
                Toggle("Bloquear anuncios", isOn: $adBlock)
                Text("Se aplica al siguiente vídeo que pongas en el mini. YouTube cambia sus anuncios a menudo: si se cuela alguno, Muesca lo silencia y lo salta.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Estado") {
                LabeledContent("Lector de música", value: np.available ? "Funcionando" : "No disponible")
                LabeledContent("Sonando ahora", value: np.hasMedia ? "\(np.title) — \(np.artist)" : "Nada")
                LabeledContent("Origen", value: np.appName ?? "—")
                Text("Funciona con cualquier app o web que use los controles multimedia de macOS: Spotify, Música, Podcasts, YouTube en Safari/Chrome/Brave, VLC, etc. No hace falta dar permisos de Automatización.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ClipboardSettings: View {
    @AppStorage(Pref.clipboardLimit) var limit = 200
    @AppStorage(Pref.clipboardClearOnQuit) var clearOnQuit = false
    var body: some View {
        Form {
            Section("Historial") {
                Stepper("Guardar hasta \(limit) elementos (más los fijados)", value: $limit, in: 20...2000, step: 20)
                Toggle("Borrar el historial al salir (conserva fijados)", isOn: $clearOnQuit)
                Button("Borrar todo ahora") { ClipboardService.shared.clear(keepPinned: false) }
            }
            Section("Privacidad") {
                Text("Las contraseñas copiadas desde gestores (1Password, Bitwarden, Llavero…) se ignoran: se marcan como ocultas y Muesca respeta esa marca. Todo se guarda solo en este Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AISettings: View {
    @AppStorage(Pref.aiModel) var model = "claude-opus-5-5"
    @AppStorage(Pref.aiSystemPrompt) var system = ""
    @Local private var key = ""
    @Local private var saved = Keychain.get("anthropic") != nil

    var body: some View {
        Form {
            Section("Anthropic") {
                SecureField(saved ? "Clave guardada (escribe otra para cambiarla)" : "sk-ant-…", text: $key)
                HStack {
                    Button("Guardar clave") { Keychain.set(key, for: "anthropic"); saved = !key.isEmpty; key = "" }.disabled(key.isEmpty)
                    if saved { Button("Borrar clave", role: .destructive) { Keychain.set(nil, for: "anthropic"); saved = false } }
                    Spacer()
                    Link("Conseguir una clave", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                }
                Picker("Modelo", selection: $model) {
                    Text("Claude Opus 5.5").tag("claude-opus-5-5")
                    Text("Claude Sonnet 5.5").tag("claude-sonnet-5-5")
                    Text("Claude Haiku 5.5 (rápido y barato)").tag("claude-haiku-5-5")
                    Text("Claude Fable 5.2").tag("claude-fable-5-2")
                }
            }
            Section("Instrucciones del sistema") {
                TextEditor(text: $system).frame(height: 90)
            }
            Text("La clave se guarda en el Llavero de macOS. Las preguntas viajan directamente a api.anthropic.com.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

struct ShortcutsInfo: View {
    var body: some View {
        Form {
            Section("Atajos globales (funcionan desde cualquier app)") {
                LabeledContent("Abrir / cerrar el notch", value: "⌥⌘N")
                LabeledContent("Portapapeles", value: "⌥⌘V")
                LabeledContent("Asistente IA", value: "⌥⌘K")
                LabeledContent("Traductor", value: "⌥⌘T")
                LabeledContent("Reproducir / pausar música", value: "⌥⌘Espacio")
                LabeledContent("Mini reproductor de YouTube", value: "⌥⌘M")
            }
            Section("Gestos") {
                Text("• Pasa el ratón por el notch para abrirlo.\n• Arrastra archivos, imágenes o texto hacia el notch para guardarlos en la bandeja.\n• Saca los archivos de la bandeja arrastrándolos a donde quieras.\n• Suelta archivos en la zona AirDrop para enviarlos.\n• Clic en un elemento del portapapeles para copiarlo; arrástralo para pegarlo.\n• Fija (📌) el notch para que no se cierre.")
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
    }
}
