import SwiftUI
import QuartzCore
import AuraCore
import AuraDesignSystem
import AuraNotchSurface
import AuraShelf
import AuraMedia
import AuraWidgets
import AuraCalendar
import AuraHome
import AuraClipboard
import AuraAlerts
import AuraUsage

/// Puente entre el controlador de ventana (CORE) y las vistas del design system (DESIGN).
/// Es el único sitio que conoce a ambos; las vistas siguen siendo funciones puras de props.
@MainActor final class SurfaceBridge {
    weak var surface: SurfaceWindowController?
    var onOpenSettings: () -> Void = {}
    var shelf: ShelfService?
    var media: MediaService?
    var timer: TimerService?
    var battery: BatteryService?
    var widgets: WidgetRegistry?
    var calendar: CalendarService?
    var alerts: AlertCenter?
    var clipboard: ClipboardService?
    let usage = UsageService()
    var lyrics = LyricsService()
    var showLyrics: Binding<Bool> = .constant(false)
    var homeOrder: Binding<[String]> = .constant([])
    var modules: () -> [NotchModule] = { NotchModule.allCases }
    var showCompactTitle: () -> Bool = { true }
    var accent: () -> AccentTheme = { .system }

    /// Texto breve del compacto; el del temporizador depende de la hora, por eso recibe la fecha.
    /// Los avisos siempre llevan su texto; canción y temporizador solo con `showCompactTitle`.
    func compactDetail(at date: Date) -> String? {
        if let text = alerts?.current?.text { return text }
        guard showCompactTitle() else { return nil }
        return timer?.compactInfo(at: date)?.detail ?? media?.compactInfo?.detail
    }
    var timerIsRunning: Bool { if case .running = timer?.phase { true } else { false } }
    /// Alto del notch físico (en modo flotante no hay zona que reservar).
    var topInset: CGFloat { surface?.layout?.mode == .notch ? surface?.layout?.idle.height ?? 0 : 0 }
    var centerGap: CGFloat { surface?.layout?.mode == .notch ? surface?.layout?.idle.width ?? 0 : 0 }
}

struct SurfaceRootView: View {
    let model: SurfaceViewModel
    let bridge: SurfaceBridge
    @State private var lastModule: NotchModule = .home

    /// Color del tema; `nil` con el tema «Sistema» (se deja el acento de macOS).
    private var accentOverride: Color? { let t = bridge.accent(); return t == .system ? nil : t.color }

    private var activeModule: NotchModule? {
        switch model.state {
        case .expanding(let m), .expanded(let m): m
        default: nil
        }
    }

    var body: some View {
        let r = model.shapeRect
        let _ = traceFrame(model, r)
        let p = model.motion == .full ? model.progress : (model.progress >= 0.5 ? 1 : 0)
        // AN-02: el contenido entra después del contenedor y se retira antes (AN-03).
        let expandedOpacity = max(0, min(1, (p - 0.55) / 0.45))
        let compactOpacity = max(0, min(1, 1 - p * 3))
        let shape = NotchShape(topRadius: 6 + 8 * p, bottomRadius: 10 + (Radius.panel - 10) * p)

        ZStack(alignment: .top) {
            shape.fill(AuraColor.surface.color)
            if compactOpacity > 0 {
                CompactHost(bridge: bridge, activity: compactActivity, centerGap: bridge.centerGap).opacity(compactOpacity)
            }
            // Contenido siempre vivo y oculto: crearlo a mitad de la apertura costaba ~3 fotogramas (medido).
            // En su propia vista: este `body` corre en cada fotograma y no debe arrastrar al contenido.
            PanelHost(bridge: bridge, module: lastModule, topInset: bridge.topInset, size: model.expandedFrame.size)
                .frame(width: r.width, height: r.height, alignment: .top)
                .environment(\.auraPanelOpen, expandedOpacity > 0.01)
                .opacity(expandedOpacity)
                .allowsHitTesting(p >= 1)
                .accessibilityHidden(expandedOpacity < 0.01)
        }
        .clipShape(shape)
        .environment(\.auraAccent, accentOverride)
        .environment(\.auraMotion, model.motion)
        .tint(accentOverride)
        .frame(width: r.width, height: r.height)
        .offset(x: r.minX)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .onChange(of: activeModule) { _, m in if let m { lastModule = m } }
        .onAppear { if let m = activeModule { lastModule = m } }
    }

    private var compactActivity: ActivityKind? {
        if case .compact(let a) = model.state { a } else { nil }
    }
}

/// Notch cerrado. Refresco de 1 s SOLO mientras el temporizador corre; en reposo no hay ticks (§4.2.4).
private struct CompactHost: View {
    let bridge: SurfaceBridge
    let activity: ActivityKind?
    let centerGap: CGFloat

    var body: some View {
        if bridge.timerIsRunning {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in content(at: ctx.date) }
        } else {
            content(at: .now)
        }
    }

    private func content(at date: Date) -> some View {
        CompactContent(activity: activity, detail: bridge.compactDetail(at: date), centerGap: centerGap,
                       artwork: bridge.media?.current?.item.artworkData)
    }
}

/// Panel abierto: solo se reevalúa si cambian el módulo, el tamaño o los datos que lee, nunca por fotograma.
private struct PanelHost: View {
    let bridge: SurfaceBridge
    let module: NotchModule
    let topInset: CGFloat
    let size: CGSize
    private let motion = MotionEnvironment()

    init(bridge: SurfaceBridge, module: NotchModule, topInset: CGFloat, size: CGSize) {
        self.bridge = bridge; self.module = module; self.topInset = topInset; self.size = size
    }

    var body: some View {
        ExpandedChrome(module: module, modules: bridge.modules(), topInset: topInset,
                       onSelect: { bridge.surface?.send(.selectModule($0)) },
                       onOpenSettings: { bridge.onOpenSettings() }) {
            ZStack(alignment: .topLeading) {
                moduleContent(module).id(module).transition(Motion.contentTransition(motion.value))
            }
            .animation(Motion.animation(.switchModule, motion.value), value: module)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    @ViewBuilder private func moduleContent(_ m: NotchModule) -> some View {
        if m == .home {
            // Servicios de módulos desactivados → nil (Inicio no muestra su tarjeta).
            let on = Set(bridge.modules())
            HomeView(media: on.contains(.media) ? bridge.media : nil, timer: on.contains(.widgets) ? bridge.timer : nil,
                     calendar: on.contains(.calendar) ? bridge.calendar : nil, shelf: on.contains(.shelf) ? bridge.shelf : nil,
                     battery: on.contains(.widgets) ? bridge.battery : nil,
                     clipboard: on.contains(.clipboard) ? bridge.clipboard : nil,
                     usage: on.contains(.usage) ? bridge.usage : nil, order: bridge.homeOrder,
                     onNavigate: { bridge.surface?.send(.selectModule($0)) })
        }
        else if m == .shelf, let shelf = bridge.shelf { ShelfView(service: shelf) }
        else if m == .media, let media = bridge.media { MediaView(service: media, lyrics: bridge.lyrics, showLyrics: bridge.showLyrics) }
        else if m == .widgets, let widgets = bridge.widgets { WidgetsView(registry: widgets) }
        else if m == .calendar, let calendar = bridge.calendar { CalendarView(service: calendar) }
        else if m == .clipboard, let clipboard = bridge.clipboard { ClipboardView(service: clipboard) }
        else if m == .usage { UsageView(service: bridge.usage) }
        else { ModulePlaceholder(module: m) }
    }
}

/// Contenido provisional por módulo hasta que FEATURES entregue los reales (Sprints 2–4).
private struct ModulePlaceholder: View {
    let module: NotchModule
    var body: some View {
        EmptyStateView(symbol: module.symbolName, title: Strings.moduleTitle(module),
                       message: String(localized: "Este módulo aún no está disponible."))
    }
}

/// Herramienta de desarrollo: `AURA_TRACE=1` imprime (hora, progreso, alto, estado) por fotograma.
private let tracingEnabled = ProcessInfo.processInfo.environment["AURA_TRACE"] != nil

@MainActor func traceFrame(_ model: SurfaceViewModel, _ r: CGRect) {
    guard tracingEnabled else { return }
    FileHandle.standardError.write(Data(String(format: "TRACE %.4f %.3f %.1f %@\n", CACurrentMediaTime(), model.progress, r.height, "\(model.state)").utf8))
}
