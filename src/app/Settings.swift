// Impostazioni: si aprono dentro il pannello con la ghiera, accanto alla luna.
// Tre temi vivi da scegliere, quanto è grande la figura e pochi interruttori. Tutto cambia subito e resta dopo il riavvio.
import ServiceManagement
import SwiftUI

/// La ghiera nel pannello: apre e chiude le impostazioni.
struct GearToggle: View {
    @Binding var on: Bool
    @State private var hover = false
    var body: some View {
        Button { on.toggle() } label: {
            Image(systemName: on ? "gearshape.fill" : "gearshape")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 0.95 : (hover ? 0.8 : 0.4)))
                .rotationEffect(.degrees(on ? 120 : (hover ? 30 : 0)))
                .scaleEffect(hover ? 1.14 : 1)
                .animation(.spring(response: 0.5, dampingFraction: 0.6), value: on)
                .frame(width: 26, height: 26)
                .background(Circle().fill(.white.opacity(on ? 0.12 : (hover ? 0.08 : 0))))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(on ? "Torna alle sessioni" : "Impostazioni")
        .accessibilityLabel(on ? "Torna alle sessioni" : "Impostazioni")
        .animation(.spring(response: 0.25, dampingFraction: 0.5), value: hover)
    }
}

struct SettingsPanel: View {
    var onJokes: (Bool) -> Void = { _ in }
    var onSize: (Double) -> Void = { _ in }
    @AppStorage(L.sizeKey) private var size = 1.0
    @AppStorage(World.key) private var world: World = .globe
    @AppStorage(Gag.key) private var jokes = true
    @State private var login = false
    @State private var linked = false

    static let worldsH: CGFloat = 92, rowH: CGFloat = 38, footH: CGFloat = 26
    static let height = worldsH + 4 * rowH + footH

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(World.allCases) { w in WorldCell(world: w, on: w == world) { world = w } }
            }
            .frame(height: Self.worldsH, alignment: .top)
            SizeRow(value: size, set: onSize)
            SettingRow(title: "Inside joke", on: jokes) { jokes.toggle(); onJokes(jokes) }
            SettingRow(title: "Apri all'avvio del Mac", on: login) {
                try? login ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register()
                refresh()
            }
            SettingRow(title: "Collegata a Claude Code", on: linked) {
                // fuori dal clic, così la finestra di conferma non blocca il pannello
                let on = !linked
                DispatchQueue.main.async {
                    on ? HookSetup.connectInteractively() : HookSetup.disconnectInteractively()
                    refresh()
                }
            }
            Text("Versione \(Updater.current)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.35))
                .frame(height: Self.footH)
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        login = SMAppService.mainApp.status == .enabled
        linked = HookSetup.isInstalled()
    }
}

/// Un tema. Si muove solo quello scelto; gli altri stanno fermi e festeggiano se ci passi sopra.
private struct WorldCell: View {
    let world: World
    let on: Bool
    let pick: () -> Void
    @State private var hover = false
    @State private var settle = Date.distantPast   // finisce il gesto prima di fermarsi
    @State private var hand = Stagehand()
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: L.rowCorner, style: .continuous)
        Button(action: pick) {
            VStack(spacing: 5) {
                TimelineView(.animation) { tl in
                    let t = hand.time(tl.date.timeIntervalSinceReferenceDate, pace: on || hover || tl.date < settle ? 1 : 0)
                    Figure(actor: hand.actor(world, hover ? .done : .working, "mondo", t: t, look: false, calm: true), t: t, size: L.base)
                }
                Text(world.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(on ? 0.95 : 0.55))
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.h)
            .background(shape.fill(.white.opacity(on ? 0.1 : (hover ? 0.05 : 0))))
            .overlay(shape.strokeBorder(.white.opacity(on ? 0.3 : 0), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0; if !$0 { settle = Date().addingTimeInterval(2.5) } }
        .accessibilityLabel(world.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(.easeOut(duration: 0.15), value: on)
    }
    static let h: CGFloat = 84
}

/// Quanto è grande la figura. Mentre trascini cambia quella vera, qui sopra: non serve un numero.
private struct SizeRow: View {
    let value: Double
    let set: (Double) -> Void
    @State private var drag = false
    static let w: CGFloat = 116, knob: CGFloat = 16
    private static func place(_ i: Int) -> CGFloat { knob / 2 + CGFloat(i) / CGFloat(L.sizes.count - 1) * (w - knob) }
    var body: some View {
        let now = L.sizeStop(value), x = Self.place(now)
        HStack {
            Text("Grandezza").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 8)
            Text("\(Int((L.sizes[now] * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                .padding(.trailing, 4)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: 4)
                Capsule().fill(.white.opacity(0.6)).frame(width: x, height: 4)
                ForEach(L.sizes.indices, id: \.self) { i in   // i punti fissi
                    Circle().fill(i <= now ? Color(white: 0.62) : Color(white: 0.26)).frame(width: 7, height: 7).offset(x: Self.place(i) - 3.5)
                }
                Circle().fill(.white).frame(width: Self.knob, height: Self.knob)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .scaleEffect(drag ? 1.15 : 1)
                    .offset(x: x - Self.knob / 2)
            }
            .frame(width: Self.w, height: SettingsPanel.rowH)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    drag = true
                    let u = min(max((g.location.x - Self.knob / 2) / (Self.w - Self.knob), 0), 1)
                    let i = Int((u * CGFloat(L.sizes.count - 1)).rounded())
                    guard i != now else { return }
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) { set(L.sizes[i]) }
                }
                .onEnded { _ in drag = false })
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: drag)
        }
        .padding(.leading, 13).padding(.trailing, 10)
        .frame(height: SettingsPanel.rowH)
        .accessibilityElement()
        .accessibilityLabel("Grandezza")
        .accessibilityValue("\(Int((L.sizes[now] * 100).rounded()))%")
        .accessibilityAdjustableAction { d in set(L.sizes[min(max(now + (d == .increment ? 1 : -1), 0), L.sizes.count - 1)]) }
    }
}

/// Tutta la riga è cliccabile. L'interruttore è disegnato qui: quello di sistema resta grigio,
/// perché il pannello non diventa mai la finestra attiva.
private struct SettingRow: View {
    let title: String
    let on: Bool
    let flip: () -> Void
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsPanel.rowH / 2, style: .continuous)
        Button(action: flip) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 8)
                Capsule().fill(on ? SState.done.accent : .white.opacity(0.18))
                    .frame(width: 30, height: 18)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    }
                    .animation(.spring(response: 0.25, dampingFraction: 0.75), value: on)
            }
            .padding(.leading, 13).padding(.trailing, 10)
            .frame(height: SettingsPanel.rowH)
            .background(shape.fill(.white.opacity(hover ? 0.07 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(on ? "Acceso" : "Spento")
    }
}
