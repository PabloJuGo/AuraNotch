import AppKit
import AuraCore
import AuraDesignSystem
import SwiftUI

/// UI-06. Estados: loading, sin reproductor, error, ready. Solo muestra controles con capacidad declarada.
/// El progreso se interpola con TimelineView únicamente mientras reproduce y la vista está visible.
public struct MediaView: View {
    let service: MediaService
    let lyrics: LyricsService
    let showLyrics: Binding<Bool>
    @State private var visible = false
    @Environment(\.auraPanelOpen) private var panelOpen
    @Environment(\.auraMotion) private var motionOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(service: MediaService, lyrics: LyricsService = LyricsService(), showLyrics: Binding<Bool> = .constant(false)) {
        self.service = service; self.lyrics = lyrics; self.showLyrics = showLyrics
    }

    private var motion: MotionPreference { .resolve(override: motionOverride, systemReduceMotion: reduceMotion) }

    public var body: some View {
        content
            .padding(Space.sm)
            .animation(Motion.animation(.switchModule, motion), value: service.state)
            .onAppear { visible = true }
            .task(id: panelOpen) {
                guard panelOpen else { return }
                await service.refreshAuthorization()
                await service.syncPosition()
            }
            .onDisappear { visible = false }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(MediaStrings.group)
    }

    @ViewBuilder private var content: some View {
        switch service.state {
        case .loading:
            VStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text(MediaStrings.loading).font(AuraFont.secondary).foregroundStyle(AuraColor.secondaryText.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        case .noPlayer:
            EmptyStateView(symbol: "music.note", title: MediaStrings.noPlayerTitle, message: MediaStrings.noPlayerMessage)
        case .error(let message):
            ErrorStateView(title: MediaStrings.errorTitle, cause: message, solution: MediaStrings.errorSolution,
                           onRetry: { service.start() })
        case .ready:
            if let snap = service.current { ready(snap) }
        }
    }

    /// Con letra, el reproductor se recoge en una columna y la letra ocupa el resto; sin ella, portada y datos en horizontal.
    /// `AnyLayout` conserva la identidad de las vistas: el cambio es un solo movimiento, no dos pantallas.
    private func ready(_ snap: MediaSnapshot) -> some View {
        let item = snap.item
        let controls = MediaControls(snap.capabilities, isPlaying: item.isPlaying)
        let withLyrics = showLyrics.wrappedValue
        let layout = withLyrics ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.sm))
                                : AnyLayout(HStackLayout(alignment: .center, spacing: Space.lg + Space.xs))
        _ = service.positionEpoch  // dependencia observable: un seek externo redibuja el progreso
        return HStack(spacing: Space.xl) {
            layout {
                ArtworkView(data: item.artworkData, size: withLyrics ? 104 : 144, radius: Radius.card)
                    .background {
                        ArtworkGlow(data: item.artworkData, halo: true).scaleEffect(ArtworkLight.haloScale).opacity(item.isPlaying ? 0.7 : 0.25)
                    }
                    .scaleEffect(item.isPlaying ? 1 : 0.94)
                    .opacity(item.isPlaying ? 1 : 0.7)
                VStack(alignment: .leading, spacing: Space.xs) {
                    header(snap)
                    Text(item.title).font(withLyrics ? AuraFont.moduleTitle : .title2.weight(.semibold))
                        .foregroundStyle(AuraColor.primaryText.color).lineLimit(1).help(item.title)
                    if let artist = item.artist {
                        Text(artist).font(AuraFont.body).foregroundStyle(AuraColor.secondaryText.color).lineLimit(1)
                    }
                    progress(item, seekable: controls.seek)
                    transport(controls, isPlaying: item.isPlaying)
                    authSection(snap)
                    if let err = service.actionError {
                        Text(err).font(AuraFont.secondary).foregroundStyle(AuraColor.warning.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: withLyrics ? 216 : .infinity, alignment: .leading)
            if withLyrics {
                LyricsView(service: service, lyrics: lyrics, item: item, canSeek: controls.seek, active: visible && panelOpen, motion: motion)
                    .transition(motion == .full ? .opacity.combined(with: .offset(x: 24)) : .opacity)
            }
        }
        .frame(maxHeight: .infinity) // centrado en el alto del panel
        .animation(motion == .full ? .spring(duration: 0.45, bounce: 0.1) : Motion.animation(.switchModule, motion), value: withLyrics)
        .animation(motion == .full ? .spring(duration: 0.4, bounce: 0.2) : Motion.animation(.switchModule, motion), value: item.isPlaying)
        .accessibilityElement(children: .contain)
    }

    private func header(_ snap: MediaSnapshot) -> some View {
        HStack(spacing: Space.xs) {
            Text(MediaStrings.sourceName(snap.providerID)).font(AuraFont.secondary)
                .foregroundStyle(AuraColor.secondaryText.color)
            if service.sources.count > 1 {
                Menu {
                    ForEach(service.sources, id: \.self) { id in
                        Button(MediaStrings.sourceName(id)) { service.selectSource(id) }
                    }
                } label: { Image(systemName: "chevron.up.chevron.down").font(AuraFont.secondary) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(MediaStrings.source)
            }
        }
    }

    @ViewBuilder private func progress(_ item: MediaItem, seekable: Bool) -> some View {
        if let duration = item.duration, duration > 0, service.position(at: Date()) != nil {
            TimelineView(.animation(minimumInterval: 1, paused: !(item.isPlaying && visible && panelOpen))) { ctx in
                let pos = service.position(at: ctx.date) ?? 0
                ProgressBar(position: pos, duration: duration,
                            onSeek: seekable ? { t in Task { await service.seek(to: t) } } : nil)
                    .accessibilityRepresentation {
                        ProgressView(value: min(pos, duration), total: duration)
                            .accessibilityLabel(MediaStrings.progress)
                            .accessibilityValue(MediaStrings.progressValue(MediaFormat.time(pos), MediaFormat.time(duration)))
                            .accessibilityAddTraits(.updatesFrequently)
                            .accessibilityAdjustableAction { dir in
                                guard seekable else { return }
                                let delta: TimeInterval = dir == .increment ? 10 : -10
                                Task { await service.seek(by: delta) }
                            }
                    }
            }
        }
    }

    /// Abrir el reproductor a la izquierda, transporte en el centro y la letra a la derecha: siempre en el mismo sitio.
    private func transport(_ c: MediaControls, isPlaying: Bool) -> some View {
        HStack(spacing: Space.xs) {
            if c.open { iconButton("arrow.up.forward.app", MediaStrings.open, size: 13, secondary: true) { await service.openSource() } }
            Spacer(minLength: 0)
            if c.previous { iconButton("backward.fill", MediaStrings.previous, size: 15) { await service.skip(forward: false) } }
            if c.playPause {
                iconButton(isPlaying ? "pause.fill" : "play.fill", isPlaying ? MediaStrings.pause : MediaStrings.play, size: 18, glass: true) {
                    await service.togglePlayPause()
                }
            }
            if c.next { iconButton("forward.fill", MediaStrings.next, size: 15) { await service.skip(forward: true) } }
            Spacer(minLength: 0)
            let on = showLyrics.wrappedValue, label = on ? MediaStrings.hideLyrics : MediaStrings.showLyrics
            Button { showLyrics.wrappedValue.toggle() } label: {
                Image(systemName: on ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 13, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(TransportButtonStyle(secondary: !on))
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
            .help(label)
        }
        .padding(.top, Space.xs)
    }

    private func iconButton(_ symbol: String, _ label: String, size: CGFloat, secondary: Bool = false, glass: Bool = false,
                            _ action: @escaping @MainActor () async -> Void) -> some View {
        TransportButton(symbol: symbol, label: label, size: size, secondary: secondary, glass: glass, action: action)
    }

    /// Sin permiso de control: explicación + botón. El diálogo solo se dispara al pulsar.
    @ViewBuilder private func authSection(_ snap: MediaSnapshot) -> some View {
        if !snap.capabilities.contains(.play) {
            switch snap.authorization {
            case .notDetermined:
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(MediaStrings.authExplanation).font(AuraFont.secondary)
                        .foregroundStyle(AuraColor.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                    Button(MediaStrings.allowControl) { Task { await service.requestAuthorization() } }
                        .buttonStyle(AuraButtonStyle(emphasis: .filled))
                }
            case .denied:
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(MediaStrings.authDenied).font(AuraFont.secondary)
                        .foregroundStyle(AuraColor.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                    Button(Strings.openSettings) { Self.openAutomationSettings() }
                        .buttonStyle(AuraButtonStyle(emphasis: .filled))
                }
            default: EmptyView()
            }
        }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Línea fina de progreso para el resumen de Inicio; solo tiene reloj mientras suena con el panel abierto.
public struct NowPlayingLine: View {
    let service: MediaService
    @Environment(\.auraPanelOpen) private var panelOpen
    public init(service: MediaService) { self.service = service }

    public var body: some View {
        _ = service.positionEpoch
        return Group {
            if let item = service.current?.item, let duration = item.duration, duration > 0, service.position(at: Date()) != nil {
                TimelineView(.animation(minimumInterval: 1, paused: !(item.isPlaying && panelOpen))) { ctx in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.2))
                            Capsule().fill(.white).frame(width: geo.size.width * min(max((service.position(at: ctx.date) ?? 0) / duration, 0), 1))
                        }
                    }
                }
                .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Botón de transporte con su icono (Multimedia e Inicio).
public struct TransportButton: View {
    let symbol: String, label: String, size: CGFloat, secondary: Bool, glass: Bool
    let action: @MainActor () async -> Void

    public init(symbol: String, label: String, size: CGFloat, secondary: Bool = false, glass: Bool = false,
                action: @escaping @MainActor () async -> Void) {
        self.symbol = symbol; self.label = label; self.size = size; self.secondary = secondary; self.glass = glass; self.action = action
    }

    public var body: some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TransportButtonStyle(secondary: secondary, glass: glass))
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Discos de Liquid Glass; el principal es mayor y más claro.
struct TransportButtonStyle: ButtonStyle {
    var secondary = false, glass = false
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, secondary: secondary, glass: glass) }

    private struct Styled: View {
        let configuration: ButtonStyle.Configuration
        let secondary: Bool, glass: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            let side: CGFloat = glass ? 44 : 32
            configuration.label
                .foregroundStyle((secondary && !hovering ? AuraColor.secondaryText : AuraColor.primaryText).color)
                .frame(width: side, height: side)
                .background {
                    Color.clear.auraGlass(Circle(), tint: hovering ? .white.opacity(0.3) : glass ? .white.opacity(0.2) : nil)
                }
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
        }
    }
}

enum MediaFormat {
    static func time(_ t: TimeInterval) -> String {
        let s = Int(max(0, t)); return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Barra de progreso; con `onSeek` se puede pulsar o arrastrar (engorda al pasar el ratón).
struct ProgressBar: View {
    let position: TimeInterval, duration: TimeInterval
    var onSeek: ((TimeInterval) -> Void)?
    @State private var dragging: TimeInterval?
    @State private var hovering = false

    var body: some View {
        let shown = dragging ?? position
        let thick = onSeek != nil && (hovering || dragging != nil)
        HStack(spacing: Space.sm) {
            Text(MediaFormat.time(shown)).font(AuraFont.numeric).foregroundStyle(AuraColor.secondaryText.color)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(AuraColor.separator.color)
                    Capsule().fill(AuraColor.primaryText.color)
                        .frame(width: geo.size.width * min(max(shown / duration, 0), 1))
                }
                .frame(height: thick ? 7 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragging = duration * min(max($0.location.x / max(geo.size.width, 1), 0), 1) }
                    .onEnded { _ in if let d = dragging { onSeek?(d) }; dragging = nil }, including: onSeek == nil ? .none : .all)
            }
            .frame(height: 18)
            .onHover { hovering = $0 }
            .animation(.spring(duration: 0.25, bounce: 0), value: thick)
            Text(MediaFormat.time(duration)).font(AuraFont.numeric).foregroundStyle(AuraColor.secondaryText.color)
        }
    }
}
