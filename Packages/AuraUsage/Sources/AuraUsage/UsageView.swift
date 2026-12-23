import AuraCore
import AuraDesignSystem
import SwiftUI

/// Uso de cada proveedor de T3 Code: una tarjeta por proveedor, una barra por límite.
public struct UsageView: View {
    let service: UsageService
    let now: () -> Date
    @Environment(\.auraPanelOpen) private var panelOpen

    public init(service: UsageService, now: @escaping () -> Date = Date.init) { self.service = service; self.now = now }

    public var body: some View {
        Group {
            if service.providers.isEmpty {
                EmptyStateView(symbol: NotchModule.usage.symbolName, title: UsageStrings.emptyTitle, message: UsageStrings.emptyMessage)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: Space.sm) {
                        ForEach(Array(stride(from: 0, to: service.providers.count, by: 3)), id: \.self) { i in
                            HStack(alignment: .top, spacing: Space.sm) {
                                ForEach(service.providers[i..<min(i + 3, service.providers.count)]) { ProviderCard(provider: $0, now: now()) }
                            }
                                .fixedSize(horizontal: false, vertical: true)  // misma altura en la fila
                        }
                    }
                }
            }
        }
        // Solo con el panel abierto: al cerrarlo la tarea se cancela y no queda ningún reloj.
        .task(id: panelOpen) {
            while panelOpen, !Task.isCancelled {
                service.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.moduleTitle(.usage))
    }
}

private struct ProviderCard: View {
    let provider: ProviderUsage
    let now: Date

    private var color: Color { UsageColor.of(provider.id) }

    var body: some View {
        VStack(spacing: Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(provider.name).font(AuraFont.moduleTitle).foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // Solo si la lectura es vieja: reciente, la hora no aporta nada.
                if let checked = provider.checkedAt, now.timeIntervalSince(checked) > 15 * 60 {
                    Label(UsageStrings.span(checked, now), systemImage: "clock").labelStyle(.titleAndIcon).font(.caption2)
                        .foregroundStyle(AuraColor.secondaryText.color).fixedSize()
                        .help(UsageStrings.read(UsageStrings.span(checked, now))).accessibilityLabel(UsageStrings.read(UsageStrings.span(checked, now)))
                }
            }
            if let main = provider.main {
                hero(main)
                let rest = provider.windows.filter { $0.id != main.id }
                if !rest.isEmpty { VStack(spacing: Space.sm + 2) { ForEach(rest) { row($0) } } }
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .auraCard()
        .help(provider.plan ?? provider.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel([provider.name, provider.plan].compactMap { $0 }.joined(separator: ", "))
    }

    /// Lo que hace falta saber: cuándo se agota si va demasiado rápido y, si no, cuándo se reinicia.
    private func forecast(_ w: UsageWindow) -> (text: String, urgent: Bool)? {
        if w.hasReset(at: now) { return (UsageStrings.reset, false) }
        if let out = w.runsOut(read: provider.checkedAt ?? now), out > now { return (UsageStrings.runsOut(UsageStrings.span(now, out)), true) }
        return w.resetsAt.map { (UsageStrings.resets(UsageStrings.span(now, $0)), false) }
    }

    private func hero(_ w: UsageWindow) -> some View {
        let used = w.used(at: now), info = forecast(w)
        return VStack(spacing: Space.sm) {
            UsageRing(used: used, elapsed: w.elapsed(at: now), color: color, size: 92, line: 9) {
                VStack(spacing: -1) {
                    Text(UsageStrings.percent(Int(used.rounded()))).font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(AuraColor.primaryText.color).contentTransition(.numericText(value: used))
                    Text(UsageStrings.window(w)).font(.caption2).foregroundStyle(AuraColor.secondaryText.color).lineLimit(1)
                }
            }
            Text(info?.text ?? " ").font(AuraFont.secondary).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle((info?.urgent == true ? AuraColor.warning : AuraColor.secondaryText).color)
        }
        .frame(maxWidth: .infinity)
        .spoken(w, used, info?.text)
    }

    private func row(_ w: UsageWindow) -> some View {
        let used = w.used(at: now), info = forecast(w)
        return VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(UsageStrings.window(w)).font(AuraFont.compact).foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                Spacer(minLength: 0)
                if info?.urgent == true {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(AuraColor.warning.color)
                } else if let reset = w.resetsAt, reset > now {
                    Text(UsageStrings.span(now, reset)).font(.caption2.monospacedDigit()).foregroundStyle(AuraColor.secondaryText.color).fixedSize()
                }
                Text(UsageStrings.percent(Int(used.rounded()))).font(AuraFont.numeric.weight(.semibold))
                    .foregroundStyle(AuraColor.primaryText.color).fixedSize()
            }
            UsageBar(used: used, elapsed: w.elapsed(at: now), color: color)
        }
        .help(info?.text ?? "")
        .spoken(w, used, info?.text)
    }
}

private extension View {
    func spoken(_ w: UsageWindow, _ used: Double, _ info: String?) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel([UsageStrings.window(w), UsageStrings.spoken(UsageStrings.percent(Int(used.rounded()))), info].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Color propio por proveedor; a partir del 75 % manda el aviso.
enum UsageColor {
    static func of(_ id: String) -> Color {
        switch id {
        case let s where s.hasPrefix("claude"): Color(red: 0.93, green: 0.53, blue: 0.38)
        case let s where s.hasPrefix("codex"): Color(red: 0.36, green: 0.82, blue: 0.70)
        case let s where s.hasPrefix("antigravity"): Color(red: 0.42, green: 0.62, blue: 1.0)
        default: Color(red: 0.72, green: 0.60, blue: 1.0)
        }
    }
    static func level(_ used: Double, _ base: Color) -> Color {
        used >= 90 ? AuraColor.destructive.color : used >= 75 ? AuraColor.warning.color : base
    }
}

/// Anillo de consumo con la marca del tiempo transcurrido: el arco por delante de la marca = gastas más rápido de lo que se repone.
struct UsageRing<Center: View>: View {
    let used: Double, elapsed: Double?, color: Color, size: CGFloat, line: CGFloat
    /// Se llena al abrir el panel. En Inicio no: animaría a la vez que la propia apertura.
    var fills = true
    @ViewBuilder let center: Center
    @Environment(\.auraPanelOpen) private var open
    private let motion = MotionEnvironment()

    init(used: Double, elapsed: Double?, color: Color, size: CGFloat, line: CGFloat, fills: Bool = true, @ViewBuilder center: () -> Center) {
        self.used = used; self.elapsed = elapsed; self.color = color; self.size = size; self.line = line; self.fills = fills; self.center = center()
    }

    var body: some View {
        let tint = UsageColor.level(used, color)
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: line)
            Circle().trim(from: 0, to: open || !fills ? used / 100 : 0)
                .stroke(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .opacity(used > 0 ? 1 : 0)
                .rotationEffect(.degrees(-90))
                .animation(motion.value == .full ? .spring(duration: 0.8, bounce: 0.12) : nil, value: open)
                .animation(motion.value == .full ? .spring(duration: 0.8, bounce: 0.12) : nil, value: used)
            if let elapsed {
                Capsule().fill(.white).frame(width: 2, height: line + 3)
                    .offset(y: -(size - line) / 2).rotationEffect(.degrees(elapsed * 360))
            }
            center
        }
        .padding(line / 2)
        .frame(width: size, height: size)
    }
}

/// Barra de consumo con la misma marca de tiempo que el anillo.
private struct UsageBar: View {
    let used: Double, elapsed: Double?, color: Color

    var body: some View {
        let tint = UsageColor.level(used, color)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18)).frame(height: 6)
                // Con algo gastado, nunca menos que un punto visible.
                Capsule().fill(tint).frame(width: used > 0 ? max(6, geo.size.width * used / 100) : 0, height: 6)
                if let elapsed { Capsule().fill(.white).frame(width: 2, height: 9).offset(x: (geo.size.width - 2) * elapsed) }
            }
        }
        .frame(height: 9)
    }
}

/// Resumen para Inicio: un anillo pequeño por proveedor.
public struct UsageGlance: View {
    let provider: ProviderUsage
    let now: Date
    public init(provider: ProviderUsage, now: Date) { self.provider = provider; self.now = now }

    public var body: some View {
        if let w = provider.main {
            let used = w.used(at: now)
            HStack(spacing: 6) {
                UsageRing(used: used, elapsed: nil, color: UsageColor.of(provider.id), size: 24, line: 4, fills: false) { EmptyView() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(UsageStrings.percent(Int(used.rounded()))).font(AuraFont.numeric.weight(.semibold)).foregroundStyle(AuraColor.primaryText.color)
                    Text(provider.name).font(.caption2).foregroundStyle(AuraColor.secondaryText.color).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
