import SwiftUI
import AppKit

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var battery = BatteryService.shared
    let close: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.bottom, 14)
        }
        // Soltar cualquier cosa en el notch abierto la guarda en la bandeja.
        .onDrop(of: [.fileURL, .image, .plainText], isTargeted: nil) { providers in
            let ok = ShelfService.loadDrop(providers,
                                           files: { ShelfService.shared.add(urls: $0) },
                                           text: { ShelfService.shared.addText($0) },
                                           image: { ShelfService.shared.addImage($0) })
            if ok { vm.tab = .shelf }
            vm.dragActive = false
            return ok
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            // Pestañas a la izquierda del notch.
            HStack(spacing: 2) {
                ForEach(vm.visibleTabs) { t in
                    Button { withAnimation(.easeInOut(duration: 0.15)) { vm.tab = t } } label: {
                        Image(systemName: t.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 23, height: 22)
                            .foregroundStyle(vm.tab == t ? .white : .white.opacity(0.45))
                            .background(vm.tab == t ? Color.white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.title)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: vm.notchSize.width + 8)

            HStack(spacing: 10) {
                Text(vm.tab.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                if battery.hasBattery {
                    HStack(spacing: 4) {
                        Text("\(battery.percent)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                        BatteryGlyph(percent: battery.percent, charging: battery.pluggedIn).scaleEffect(0.85)
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .help(batteryHelp)
                }
                Button { vm.pinned.toggle() } label: {
                    Image(systemName: vm.pinned ? "pin.fill" : "pin")
                        .foregroundStyle(vm.pinned ? Color.orange : .white.opacity(0.6))
                }
                .buttonStyle(.plain).help("Mantener abierto")
                Button { (NSApp.delegate as? AppDelegate)?.openSettings(); close() } label: {
                    Image(systemName: "gearshape.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain).help("Ajustes")
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: vm.notchSize.height)
    }

    private var batteryHelp: String {
        var s = battery.pluggedIn ? (battery.charging ? "Cargando" : "Conectado") : "Batería"
        if let m = battery.minutesToFull, battery.charging { s += " · llena en \(m / 60) h \(m % 60) min" }
        if let m = battery.minutesToEmpty, !battery.pluggedIn { s += " · quedan \(m / 60) h \(m % 60) min" }
        if battery.lowPower { s += " · Modo de bajo consumo" }
        return s
    }

    @ViewBuilder private var content: some View {
        switch vm.tab {
        case .home: HomeView(vm: vm)
        case .shelf: ShelfView(vm: vm)
        case .clipboard: ClipboardView(close: close)
        case .notes: NotesView()
        case .tools: ToolsView()
        case .translate: TranslateView()
        case .ai: AIView()
        case .mirror: MirrorView()
        case .apps: AppsView(close: close)
        case .web: WebTabView()
        }
    }
}

// MARK: Piezas comunes

struct Card<Content: View>: View {
    var padding: CGFloat = 10
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Sin relleno: todo el notch desplegado es un único negro puro, igual que
            // el notch físico (pedido del usuario: nada de grises que delaten el borde).
    }
}

struct IconButton: View {
    var symbol: String
    var size: CGFloat = 14
    var tint: Color = .white
    var help: String = ""
    var action: () -> Void
    @Local private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint.opacity(hover ? 1 : 0.85))
                .frame(width: size * 2.1, height: size * 2.1)
                .background(Circle().fill(.white.opacity(hover ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct EmptyState: View {
    var symbol: String
    var title: String
    var subtitle: String = ""
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.white.opacity(0.35))
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            if !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Campo de texto que se ve bien sobre negro.
struct DarkField: View {
    var placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            .onSubmit(onSubmit)
    }
}
