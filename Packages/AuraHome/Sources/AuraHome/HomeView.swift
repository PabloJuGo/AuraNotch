import AppKit
import AuraCalendar
import AuraClipboard
import AuraCore
import AuraDesignSystem
import AuraMedia
import AuraShelf
import AuraUsage
import AuraWidgets
import SwiftUI

/// UI-05 · Inicio: resumen contextual y silencioso. Solo muestra lo que tiene contenido; sin nada relevante,
/// fecha grande y un saludo discreto. Pura función de los servicios (todos opcionales: módulo desactivado = nil).
/// No pide permisos ni carga datos; sin timers propios: el reloj del temporizador es un `TimelineView` de 1 s
/// que solo existe mientras el temporizador corre y la vista está visible.
public struct HomeView: View {
    let media: MediaService?, timer: TimerService?, calendar: CalendarService?
    let shelf: ShelfService?, battery: BatteryService?, clipboard: ClipboardService?, usage: UsageService?
    let now: () -> Date
    let order: Binding<[String]>
    let onNavigate: (NotchModule) -> Void

    @State private var visible = false
    @State private var drag = HomeDrag()
    @Environment(\.auraPanelOpen) private var panelOpen
    @Environment(\.auraMotion) private var motionOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: MotionPreference { .resolve(override: motionOverride, systemReduceMotion: reduceMotion) }

    public init(media: MediaService? = nil, timer: TimerService? = nil, calendar: CalendarService? = nil,
                shelf: ShelfService? = nil, battery: BatteryService? = nil, clipboard: ClipboardService? = nil, usage: UsageService? = nil,
                now: @escaping () -> Date = Date.init, order: Binding<[String]> = .constant([]), onNavigate: @escaping (NotchModule) -> Void) {
        self.media = media; self.timer = timer; self.calendar = calendar; self.shelf = shelf; self.battery = battery
        self.clipboard = clipboard; self.usage = usage
        self.now = now; self.order = order; self.onNavigate = onNavigate
    }

    private var inputs: HomeInputs {
        HomeInputs(media: media, timer: timer, calendar: calendar, shelf: shelf, battery: battery, clipboard: clipboard, usage: usage, now: now())
    }

    public var body: some View {
        let cards = HomeModel.cards(inputs)
        Group {
            if cards.isEmpty { quiet } else { summary(cards) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.animation(.switchModule, motion), value: cards)
        .onAppear { visible = true; if panelOpen { refreshReadings() } }
        .task { await media?.refreshAuthorization() } // consulta silenciosa (sin diálogo): habilita controles y portada
        .onChange(of: panelOpen) { _, open in if open { refreshReadings() } }
        .onDisappear { visible = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(HomeStrings.summary)
    }

    // MARK: Fecha y saludo

    private var dateText: String {
        let f = now().formatted(.dateTime.weekday(.wide).day().month(.wide))
        return f.prefix(1).uppercased() + f.dropFirst()  // solo la inicial: «Miércoles, 14 de octubre»
    }

    private var greeting: String {
        switch HomeModel.greeting(hour: Calendar.current.component(.hour, from: now())) {
        case .morning: HomeStrings.morning
        case .afternoon: HomeStrings.afternoon
        case .evening: HomeStrings.evening
        }
    }

    // MARK: Estado vacío (Quiet by default)

    private var quiet: some View {
        VStack(spacing: Space.xs) {
            Spacer(minLength: 0)
            Text(dateText)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .foregroundStyle(AuraColor.primaryText.color)
                .accessibilityAddTraits(.isHeader)
            Text(inputs.isLoading ? HomeStrings.loading : greeting)
                .font(AuraFont.body).foregroundStyle(AuraColor.secondaryText.color)
            if let battery { batteryPill(battery).padding(.top, Space.xs) }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .transition(Motion.contentTransition(motion))
    }

    // MARK: Con contenido

    /// Lecturas puntuales (sin listeners) al abrir el panel.
    private func refreshReadings() { timer?.refresh(); battery?.refresh(); usage?.refresh() }

    private func summary(_ cards: [HomeCard]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.sm) {
                header
                let full = HomeModel.fullOrder(order.wrappedValue)
                // Durante el arrastre manda su orden, pero solo con las tarjetas que sigan existiendo.
                let shown = (drag.card == nil ? full : HomeModel.merge(drag.order, into: full)).filter(cards.contains)
                HomeFlow(slots: drag.slots, lifted: drag.card, start: drag.start) {
                    ForEach(shown, id: \.self) { c in
                        ZStack { card(c) }
                            .modifier(Draggable(card: c, cards: shown, drag: drag) { order.wrappedValue = HomeModel.merge($0, into: full).map(\.rawValue) })
                            .transition(Motion.contentTransition(motion))
                    }
                }
                .coordinateSpace(.named(Draggable.space))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollClipDisabled(drag.card != nil || drag.landing != nil)  // la tarjeta en el aire no se corta en el borde
    }

    @ViewBuilder private func card(_ card: HomeCard) -> some View {
        switch card {
        case .event: if let calendar { eventsCard(calendar) }
        case .clipboard: if let clipboard { clipboardCard(clipboard) }
        case .usage: if let usage { usageCard(usage) }
        case .shelf: if let shelf { shelfCard(shelf) }
        case .media: if let media { mediaCard(media) }
        case .timer: if let timer { timerCard(timer) }
        }
    }

    /// Saludo y fecha a la izquierda y la batería como pastilla discreta a la derecha.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(greeting).font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(AuraColor.primaryText.color)
                .accessibilityAddTraits(.isHeader)
            Text(dateText).font(AuraFont.body).foregroundStyle(AuraColor.secondaryText.color)
            Spacer(minLength: 0)
            if let battery { batteryPill(battery) }
        }
    }

    @ViewBuilder private func batteryPill(_ b: BatteryService) -> some View {
        if b.state == .ready, let r = b.reading, r.hasBattery {
            let low = b.isLow, pct = r.percent.map(HomeStrings.percent) ?? ""
            let sub = low ? HomeStrings.lowBattery : r.isCharging ? HomeStrings.charging : ""
            HStack(spacing: Space.xs) {
                Image(systemName: r.isCharging ? "battery.100percent.bolt" : low ? "battery.25percent" : "battery.75percent")
                    .foregroundStyle((low ? AuraColor.warning : r.isCharging ? AuraColor.success : AuraColor.secondaryText).color)
                if !pct.isEmpty { Text(pct).font(AuraFont.numeric).foregroundStyle(AuraColor.secondaryText.color) }
            }
            .padding(.horizontal, Space.sm).padding(.vertical, 3)
            .background { Color.clear.auraGlass(Capsule(), interactive: false) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([HomeStrings.battery + " " + pct, sub].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", "))
        }
    }

    // MARK: Tarjetas

    @ViewBuilder private func timerCard(_ t: TimerService) -> some View {
        if t.isRunning && visible && panelOpen {
            // El contenido se vuelve a evaluar cada segundo; la hora se lee del reloj del servicio.
            TimelineView(.periodic(from: .now, by: 1)) { _ in timerRow(t, at: t.now) }
        } else {
            timerRow(t, at: t.now)
        }
    }

    private func timerRow(_ t: TimerService, at date: Date) -> some View {
        let r = t.remaining(at: date), clock = HomeModel.clock(r)
        let finished = t.phase == .finished
        let paused: Bool = { if case .paused = t.phase { true } else { false } }()
        let sub = finished ? HomeStrings.timerDone : paused ? HomeStrings.timerPaused : HomeStrings.timerRunning
        return HomeRow(symbol: "timer", tint: finished ? AuraColor.warning : AuraColor.accent,
                       title: finished ? HomeStrings.timerDone : clock, subtitle: HomeStrings.timer, mono: !finished,
                       label: "\(HomeStrings.timer), \(sub)" + (finished ? "" : ", \(HomeStrings.timerSpoken(HomeModel.spoken(r)))"),
                       hint: HomeStrings.hint(Strings.moduleTitle(.widgets)),
                       onTap: { onNavigate(.widgets) }) {
            if !finished {
                IconButton(symbol: paused ? "play.fill" : "pause.fill", label: paused ? HomeStrings.resume : HomeStrings.pause) {
                    paused ? t.resume() : t.pause()
                }
            }
            IconButton(symbol: "xmark", label: finished ? HomeStrings.dismiss : HomeStrings.cancelTimer) { t.cancel() }
        }
    }

    private func mediaCard(_ m: MediaService) -> some View {
        let item = m.current?.item
        let controls = m.current.map { MediaControls($0.capabilities, isPlaying: $0.item.isPlaying) }
        let playing = item?.isPlaying ?? false
        let title = item?.title ?? ""
        let sub = [item?.artist, playing ? nil : HomeStrings.mediaPaused].compactMap { $0 }.joined(separator: " · ")
        let label = "\(HomeStrings.nowPlaying): \(title)" + (sub.isEmpty ? "" : ", \(sub)")
        return HStack(spacing: Space.md) {
            Button { onNavigate(.media) } label: {
                HStack(spacing: Space.md) {
                    ArtworkView(data: item?.artworkData, size: 68, radius: Radius.control)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.bold)).foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                        Text(sub.isEmpty ? HomeStrings.nowPlaying : sub).font(AuraFont.body)
                            .foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                        NowPlayingLine(service: m).padding(.top, Space.xs + 2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityHint(HomeStrings.hint(Strings.moduleTitle(.media)))
            // Solo con capacidad declarada (si falta permiso, no hay botón: Inicio nunca lo solicita).
            HStack(spacing: Space.xs) {
                if controls?.previous == true { TransportButton(symbol: "backward.fill", label: HomeStrings.previous, size: 14) { await m.skip(forward: false) } }
                if controls?.playPause == true {
                    TransportButton(symbol: playing ? "pause.fill" : "play.fill", label: playing ? HomeStrings.pause : HomeStrings.play, size: 17, glass: true) { await m.togglePlayPause() }
                }
                if controls?.next == true { TransportButton(symbol: "forward.fill", label: HomeStrings.next, size: 14) { await m.skip(forward: true) } }
            }
        }
        .padding(Space.sm + 2)
        .auraCard {
            // Solo un reflejo de la portada, que se apaga antes de llegar a los controles.
            ArtworkGlow(data: item?.artworkData, halo: false).opacity(playing ? 0.3 : 0.12)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.55, y: 0.5)))
                .animation(.easeInOut(duration: 0.4), value: playing)
        }
        .accessibilityElement(children: .contain)
    }

    /// Eventos de hoy (hasta tres): toda la tarjeta lleva a Calendario.
    @ViewBuilder private func eventsCard(_ c: CalendarService) -> some View {
        let events = HomeModel.todayEvents(state: c.state, events: c.events, now: now())
        if events.isEmpty {
            let text: String = switch c.state {
            case .loading: HomeStrings.calendarLoading
            case .notDetermined, .noPermission, .denied: HomeStrings.calendarNeedsAccess
            case .error: HomeStrings.calendarError
            case .ready, .empty: HomeStrings.noEventsToday
            }
            ListCard(title: HomeStrings.today, module: .calendar, label: "\(HomeStrings.today): \(text)",
                     hint: HomeStrings.hint(Strings.moduleTitle(.calendar)), onTap: { onNavigate(.calendar) }) { emptyText(text) }
        } else {
            let spoken = events.map { c.accessibilityLabel($0) }.joined(separator: ". ")
            ListCard(title: HomeStrings.today, module: .calendar, label: "\(HomeStrings.today): \(spoken)",
                     hint: HomeStrings.hint(Strings.moduleTitle(.calendar)), onTap: { onNavigate(.calendar) }) {
                ForEach(events, id: \.id) { e in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.displayTitle(e)).font(AuraFont.body).foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                        Text(c.when(e)).font(AuraFont.secondary).foregroundStyle(AuraColor.secondaryText.color).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// Últimas tres copias: pulsar una la vuelve a copiar (no navega).
    @ViewBuilder private func clipboardCard(_ cb: ClipboardService) -> some View {
        let items = Array(cb.items.prefix(3))
        if items.isEmpty {
            ListCard(title: HomeStrings.clipboard, module: .clipboard, label: nil, hint: nil, onTap: nil) {
                emptyText(HomeStrings.clipboardEmpty)
            }
        } else {
            ListCard(title: HomeStrings.clipboard, module: .clipboard, label: nil, hint: nil, onTap: nil) {
                ForEach(items) { item in
                    Button { cb.copy(item.id) } label: {
                        Text(Self.summary(of: item)).font(AuraFont.body).foregroundStyle(AuraColor.primaryText.color)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.summary(of: item))
                    .accessibilityHint(HomeStrings.clipboardCopyHint)
                }
            }
        }
    }

    static func summary(of item: ClipboardItem) -> String {
        switch item.content {
        case .text(let s): s.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? s
        case .url(let u): u.host ?? u.absoluteString
        case .image: HomeStrings.clipboardImage()
        }
    }

    /// Lo gastado en la semana de cada proveedor; el detalle está en su módulo.
    private func usageCard(_ u: UsageService) -> some View {
        let shown = u.providers.prefix(3), date = now()
        let spoken = shown.map { "\($0.name) \(HomeStrings.percent(Int(($0.main?.used(at: date) ?? 0).rounded())))" }.joined(separator: ", ")
        return ListCard(title: Strings.moduleTitle(.usage), module: .usage, label: "\(Strings.moduleTitle(.usage)): \(spoken)",
                        hint: HomeStrings.hint(Strings.moduleTitle(.usage)), onTap: { onNavigate(.usage) }) {
            HStack(spacing: Space.sm) { ForEach(shown) { UsageGlance(provider: $0, now: date) } }
        }
    }

    /// Estantería: nombres de los últimos elementos; toda la tarjeta lleva a ella.
    private func shelfCard(_ s: ShelfService) -> some View {
        let text = HomeStrings.shelfCount(s.items.count)
        let names = s.items.suffix(3).reversed().map(\.name).joined(separator: " · ")
        return ListCard(title: HomeStrings.shelf, module: .shelf, label: s.items.isEmpty ? HomeStrings.shelfEmpty : text,
                        hint: HomeStrings.hint(Strings.moduleTitle(.shelf)), onTap: { onNavigate(.shelf) }) {
            if s.items.isEmpty { emptyText(HomeStrings.shelfEmpty) }
            else {
                Text(names).font(AuraFont.body).foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Texto de estado de una tarjeta sin contenido.
    private func emptyText(_ s: String) -> some View {
        Text(s).font(AuraFont.secondary).foregroundStyle(AuraColor.secondaryText.color)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tarjeta con título e icono arriba y contenido debajo. Con `onTap` es un único botón de navegación.
private struct ListCard<Content: View>: View {
    let title: String, module: NotchModule, label: String?, hint: String?, onTap: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var hovering = false
    @Environment(\.auraAccent) private var accent

    var body: some View {
        let box = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: module.symbolName).font(.system(size: 11, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background((accent ?? module.tint).gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title).font(AuraFont.compact).foregroundStyle(AuraColor.primaryText.color)
            }
            .accessibilityHidden(label != nil)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Space.sm)
        .auraCard(hovering: hovering && onTap != nil)
        .onHover { hovering = $0 }
        if let onTap {
            Button(action: onTap) { box.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label ?? title)
                .accessibilityHint(hint ?? "")
        } else {
            box.accessibilityElement(children: .contain).accessibilityLabel(title)
        }
    }
}

// MARK: - Componentes

/// Fila de tarjeta: botón de navegación (icono + texto) y acciones propias a la derecha, fuera del botón.
private struct HomeRow<Actions: View>: View {
    let symbol: String, tint: TokenColor, title: String, subtitle: String?
    var mono = false
    let label: String, hint: String, onTap: () -> Void
    @ViewBuilder let actions: Actions
    @State private var hovering = false
    @Environment(\.auraAccent) private var accent

    init(symbol: String, tint: TokenColor, title: String, subtitle: String?, mono: Bool = false, label: String, hint: String,
         onTap: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.symbol = symbol; self.tint = tint; self.title = title; self.subtitle = subtitle; self.mono = mono
        self.label = label; self.hint = hint; self.onTap = onTap; self.actions = actions()
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            Button(action: onTap) {
                HStack(spacing: Space.md) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(tint == AuraColor.accent ? accent ?? tint.color : tint.color).frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(mono ? .system(.title3, design: .rounded).weight(.semibold).monospacedDigit() : AuraFont.body)
                            .foregroundStyle(AuraColor.primaryText.color).lineLimit(1)
                        if let subtitle {
                            Text(subtitle).font(AuraFont.secondary).foregroundStyle(AuraColor.secondaryText.color).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(AuraButtonStyle())
            .accessibilityLabel(label)
            .accessibilityHint(hint)
            actions
        }
        .padding(.horizontal, Space.xs).padding(.vertical, Space.xs)
        .auraCard(hovering: hovering)
        .onHover { hovering = $0 }
    }
}

private struct IconButton: View {
    let symbol: String, label: String, action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.callout.weight(.semibold)).frame(width: 20, height: 20) }
            .buttonStyle(AuraButtonStyle(emphasis: .primary))
            .accessibilityLabel(label)
            .help(label)
    }
}
