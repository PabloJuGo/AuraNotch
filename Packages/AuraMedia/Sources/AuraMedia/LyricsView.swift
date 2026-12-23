import AppKit
import AuraCore
import AuraDesignSystem
import SwiftUI

/// Letra que sigue la canción. Sin reloj por fotograma: duerme hasta la línea siguiente y `LyricsCanvas` anima el cambio.
struct LyricsView: View {
    let service: MediaService
    let lyrics: LyricsService
    let item: MediaItem
    let canSeek: Bool
    /// Panel abierto y vista visible: fuera de ahí ni pide letras ni sigue el tiempo.
    let active: Bool
    let motion: MotionPreference
    @State private var current: Int?
    @State private var retries = 0

    /// Adelanto para que la línea ya esté en su sitio cuando se canta.
    private static let lead: TimeInterval = 0.3

    private struct LoadKey: Equatable { var track: String, active: Bool, retries: Int }
    private struct FollowKey: Equatable { var state: LyricsState, playing: Bool, epoch: Int, active: Bool }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.25), value: lyrics.state)
            .task(id: LoadKey(track: LyricsService.key(item), active: active, retries: retries)) {
                if active { await lyrics.load(item) }
            }
            .task(id: FollowKey(state: lyrics.state, playing: item.isPlaying, epoch: service.positionEpoch, active: active)) { await follow() }
            .onChange(of: LyricsService.key(item)) { current = nil }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(MediaStrings.lyrics)
    }

    private func follow() async {
        guard active, case .synced(let lines) = lyrics.state else { current = nil; return }
        while !Task.isCancelled {
            guard let p = service.position(at: Date()) else { current = nil; return }
            let t = p + Self.lead, i = LRC.index(in: lines, at: t)
            if i != current { current = i }
            let next = i.map { $0 + 1 } ?? 0
            guard item.isPlaying, lines.indices.contains(next) else { return }
            try? await Task.sleep(for: .seconds(max(0.02, lines[next].time - t)))
        }
    }

    @ViewBuilder private var content: some View {
        switch lyrics.state {
        case .loading:
            ProgressView().controlSize(.small).accessibilityLabel(MediaStrings.lyricsLoading)
        case .notFound:
            EmptyStateView(symbol: "quote.bubble", title: MediaStrings.lyricsNone, message: MediaStrings.lyricsNoneMessage)
        case .failed:
            EmptyStateView(symbol: "wifi.slash", title: MediaStrings.lyricsFailed, message: MediaStrings.lyricsFailedMessage,
                           actionTitle: Strings.retry, action: { retries += 1 })
        case .plain(let text):
            ScrollView(showsIndicators: false) {
                Text(text).font(AuraFont.body).lineSpacing(5).foregroundStyle(AuraColor.primaryText.color.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Space.xl)
            }
            .mask(Self.fade)
        case .synced(let lines): synced(lines)
        }
    }

    private func synced(_ lines: [LyricLine]) -> some View {
        LyricsCanvas(lines: lines, current: current, playing: item.isPlaying && active, epoch: service.positionEpoch, glow: ArtworkLight.of(item.artworkData)?.color ?? .white, motion: motion,
                     position: { [service] in service.position(at: Date()) },
                     onSeek: canSeek ? { [service] t in Task { await service.seek(to: t) } } : nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MediaStrings.lyrics)
            .accessibilityValue(current.map { lines[min($0, lines.count - 1)].text } ?? "")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityAdjustableAction { dir in
                let i = (current ?? 0) + (dir == .increment ? 1 : -1)
                if canSeek, lines.indices.contains(i) { Task { await service.seek(to: lines[i].time) } }
            }
    }

    private static let fade = LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                                     .init(color: .black, location: 0.74), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom)
}
