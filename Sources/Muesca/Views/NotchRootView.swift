import SwiftUI
import AppKit

/// Forma del notch: esquinas superiores que se abren hacia fuera (como el real) e
/// inferiores redondeadas. Animable, para que al desplegarse "crezca" sin saltos.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let t = topRadius, b = min(bottomRadius, r.height / 2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var np = NowPlayingService.shared
    @AppStorage(Pref.artworkBackground) var artworkBackground = false
    let close: () -> Void

    var body: some View {
        let size = vm.visibleSize
        let shape = NotchShape(topRadius: vm.expanded ? 14 : vm.topFlare, bottomRadius: vm.expanded ? 28 : 11)
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                // La carátula difuminada va como overlay de un fondo de tamaño fijo.
                // Si se pone como hija del ZStack, `scaledToFill` la hace más grande
                // que el notch, el ZStack crece y todo el contenido se desplaza hacia
                // arriba fuera de la pantalla (bug visto el 2026-11-25 con música sonando).
                Color.black
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        if vm.expanded && artworkBackground && np.isPlaying, let art = np.artwork {
                            Image(nsImage: art).resizable().scaledToFill()
                                .blur(radius: 60, opaque: true)
                                .frame(width: size.width, height: size.height)
                                .clipped()
                                .opacity(0.32)
                                .transition(.opacity)
                        }
                    }
                    .clipped()
                if vm.expanded {
                    ExpandedView(vm: vm, close: close)
                        .padding(.horizontal, 14 + 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)).animation(.easeOut(duration: 0.18).delay(0.06)))
                } else {
                    CollapsedView(vm: vm)
                        .transition(.opacity.animation(.easeOut(duration: 0.12)))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.stroke(vm.dragActive ? Color.accentColor.opacity(0.9) : .clear, lineWidth: 2))
            .shadow(color: .black.opacity(vm.expanded ? 0.55 : 0), radius: 14, y: 6)
            .contentShape(shape)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: vm.expanded)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: vm.collapsedSize)
        .preferredColorScheme(.dark)
    }
}

// MARK: Notch plegado: actividades en vivo

struct CollapsedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var np = NowPlayingService.shared
    @ObservedObject var tools = ToolsService.shared
    @ObservedObject var battery = BatteryService.shared

    var body: some View {
        let h = vm.notchSize.height
        HStack(spacing: 0) {
            left.frame(width: vm.wing, height: h).padding(.leading, vm.topFlare)
            Spacer(minLength: vm.notchSize.width)
            right.frame(width: vm.wing, height: h).padding(.trailing, vm.topFlare)
        }
        .frame(height: h)
    }

    @ViewBuilder private var left: some View {
        switch vm.live {
        case .music:
            ArtworkView(size: h - 10, radius: 5)
                .padding(.leading, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .timer:
            Image(systemName: tools.mode == .stopwatch ? "stopwatch.fill" : tools.mode == .pomodoro ? "brain.head.profile" : "timer")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
        case .battery:
            Image(systemName: battery.pluggedIn ? "bolt.fill" : "powerplug")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(battery.pluggedIn ? .green : .white)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
        case .banner(let text):
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
        case .none:
            EmptyView()
        }
    }

    private var h: CGFloat { vm.notchSize.height }

    @ViewBuilder private var right: some View {
        switch vm.live {
        case .music:
            WaveformView(color: Color(nsColor: np.accent), playing: np.isPlaying)
                .frame(width: 20, height: 14)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 8)
        case .timer:
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(tools.liveLabel ?? "")
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 6)
        case .battery:
            HStack(spacing: 3) {
                Text("\(battery.percent)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                BatteryGlyph(percent: battery.percent, charging: battery.pluggedIn)
            }
            .foregroundStyle(battery.pluggedIn ? .green : .white)
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 8)
        case .banner:
            Image(systemName: "bell.fill").foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)
        case .none:
            EmptyView()
        }
    }
}

struct ArtworkView: View {
    @ObservedObject var np = NowPlayingService.shared
    var size: CGFloat
    var radius: CGFloat

    var body: some View {
        Group {
            if let art = np.artwork {
                Image(nsImage: art).resizable().scaledToFill()
            } else if let icon = np.appIcon {
                Image(nsImage: icon).resizable().scaledToFit().padding(size * 0.08)
            } else {
                ZStack {
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .id(np.title)
        .transition(.opacity)
    }
}

/// Onda decorativa estilo isla dinámica. No escucha el audio (eso exigiría permiso
/// de grabación de pantalla/audio); se anima solo mientras suena algo.
struct WaveformView: View {
    var color: Color
    var playing: Bool
    var bars = 5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<bars, id: \.self) { i in
                    let phase = t * (3.1 + Double(i) * 0.7) + Double(i) * 1.3
                    let v = playing ? 0.3 + 0.7 * abs(sin(phase) * cos(phase * 0.47 + Double(i))) : 0.18
                    Capsule().fill(color).frame(width: 2.4).frame(height: max(2.5, 14 * v))
                }
            }
        }
    }
}

struct BatteryGlyph: View {
    var percent: Int
    var charging: Bool
    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.6), lineWidth: 1).frame(width: 22, height: 11)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(percent <= 20 && !charging ? Color.red : charging ? .green : .white)
                .frame(width: max(2, 18 * CGFloat(percent) / 100), height: 7).padding(.leading, 2)
        }
        .overlay(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.6)).frame(width: 1.5, height: 4).offset(x: 2)
        }
    }
}
