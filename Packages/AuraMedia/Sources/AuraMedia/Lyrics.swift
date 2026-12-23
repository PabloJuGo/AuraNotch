import AuraCore
import Foundation
import Observation

/// Palabra con su tramo de canto; el texto conserva el espacio final.
public struct LyricWord: Equatable, Sendable {
    public let text: String, start: TimeInterval, end: TimeInterval
    public init(text: String, start: TimeInterval, end: TimeInterval) { self.text = text; self.start = start; self.end = end }
}

public struct LyricLine: Equatable, Sendable {
    public let time: TimeInterval, words: [LyricWord]
    /// Pausa instrumental: tres puntos que se van llenando.
    public var isBreak = false
    public var text: String { isBreak ? "♪" : words.map(\.text).joined().trimmingCharacters(in: .whitespaces) }

    public init(time: TimeInterval, words: [LyricWord]) { self.time = time; self.words = words }

    /// Sin tiempos por palabra: la línea se ilumina de izquierda a derecha en un barrido corto.
    init(time: TimeInterval, text: String) {
        let parts = text.split(separator: " ")
        words = parts.enumerated().map { i, w in
            LyricWord(text: i == parts.count - 1 ? String(w) : w + " ", start: time + Double(i) * 0.05, end: time + Double(i) * 0.05 + 0.22)
        }
        self.time = time
    }

    init(breakFrom start: TimeInterval, to end: TimeInterval) {
        let step = (end - start) / 3
        time = start; isBreak = true
        words = (0..<3).map { LyricWord(text: "• ", start: start + Double($0) * step, end: start + Double($0 + 1) * step) }
    }
}

public enum LyricsState: Equatable, Sendable {
    case loading, notFound, failed
    case synced([LyricLine])
    /// Letra sin tiempos: se lee, pero no sigue la canción.
    case plain(String)
}

/// Formato LRC: `[mm:ss.xx] texto`, con varias marcas por línea y `[offset:±ms]` opcional.
public enum LRC {
    public static func parse(_ lrc: String) -> [LyricLine] {
        var offset = 0.0, found: [(time: TimeInterval, text: String)] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = raw.drop { $0.isWhitespace }, times: [TimeInterval] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let t = seconds(tag) { times.append(t) }
                else if tag.lowercased().hasPrefix("offset:") { offset = (Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0) / 1000 }
                else { break }
                rest = rest[rest.index(after: close)...].drop { $0.isWhitespace }
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            found += times.map { ($0, text) }
        }
        // Offset positivo = la letra se adelanta (convenio LRC).
        return withBreaks(found.sorted { $0.time < $1.time }.map { LyricLine(time: max(0, $0.time - offset), text: $0.text) })
    }

    /// Las líneas vacías marcan pausas: se muestran si duran, y la entrada instrumental también.
    static func withBreaks(_ lines: [LyricLine], minimum: TimeInterval = 4) -> [LyricLine] {
        guard let first = lines.first(where: { !$0.words.isEmpty }) else { return [] }
        var out: [LyricLine] = first.time >= minimum ? [LyricLine(breakFrom: 0, to: first.time)] : []
        for (i, line) in lines.enumerated() where line.time >= first.time {
            if !line.words.isEmpty { out.append(line) }
            else if let next = lines[i...].first(where: { !$0.words.isEmpty }), next.time - line.time >= minimum, out.last?.isBreak != true {
                out.append(LyricLine(breakFrom: line.time, to: next.time))
            }
        }
        return out
    }

    /// Tiempos por palabra del `lyricsfile` de lrclib (YAML con forma fija: solo se leen las claves que hacen falta).
    /// Si algo no cuadra devuelve [] y se usa el LRC normal.
    public static func parseWords(_ file: String) -> [LyricLine] {
        var lines: [(end: TimeInterval?, words: [(text: String, start: TimeInterval)])] = [], pending: String?
        func ms(_ l: Substring, _ key: String) -> TimeInterval? { l.hasPrefix(key) ? Double(l.dropFirst(key.count)).map { $0 / 1000 } : nil }
        for l in file.split(whereSeparator: \.isNewline) {
            if l.hasPrefix("- text:") { lines.append((nil, [])); pending = nil }
            else if l.hasPrefix("  - text: ") { pending = scalar(String(l.dropFirst(10))) }
            else if let t = ms(l, "    start_ms: "), let w = pending, !lines.isEmpty { lines[lines.count - 1].words.append((w, t)); pending = nil }
            else if let t = ms(l, "  end_ms: "), !lines.isEmpty { lines[lines.count - 1].end = t }
        }
        var out: [LyricLine] = []
        for line in lines {
            guard let first = line.words.first else { continue }
            let starts = line.words.map(\.start)
            guard starts == starts.sorted(), out.last.map({ $0.time <= first.start }) ?? true else { return [] }
            // Un silencio largo tras la última línea también es una pausa.
            if let end = out.last?.words.last?.end, first.start - end >= 4 { out.append(LyricLine(time: end, words: [])) }
            out.append(LyricLine(time: first.start, words: line.words.enumerated().map { i, w in
                let next = i + 1 < starts.count ? starts[i + 1] : line.end ?? w.start + 0.4
                return LyricWord(text: w.text, start: w.start, end: max(next, w.start + 0.08))
            }))
        }
        return withBreaks(out)
    }

    private static func scalar(_ s: String) -> String {
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") { return s.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
        // Las comillas dobles de YAML usan los mismos escapes que JSON en la práctica.
        if s.hasPrefix("\""), let v = try? JSONDecoder().decode(String.self, from: Data(s.utf8)) { return v }
        return s
    }

    private static func seconds(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let m = Int(parts[0]), let s = Double(parts[1]), m >= 0, s >= 0, s.isFinite else { return nil }
        return Double(m) * 60 + s
    }

    /// Última línea que ya ha empezado; nil antes de la primera.
    public static func index(in lines: [LyricLine], at t: TimeInterval) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi { let mid = (lo + hi) / 2; if lines[mid].time <= t { lo = mid + 1 } else { hi = mid } }
        return lo == 0 ? nil : lo - 1
    }
}

/// Letras de lrclib.net (base abierta, sin cuenta). Spotify no ofrece las suyas a otras apps.
/// Solo pide cuando la vista de letra está visible; caché en memoria, nunca en disco.
@MainActor @Observable
public final class LyricsService {
    public private(set) var state: LyricsState = .loading
    @ObservationIgnored private let loader: any ArtworkDataLoader
    @ObservationIgnored private var cache: [(key: String, state: LyricsState)] = []
    private static let cacheLimit = 20

    public init(loader: any ArtworkDataLoader = URLSessionArtworkLoader()) { self.loader = loader }

    static func key(_ i: MediaItem) -> String { "\(i.title)\n\(i.artist ?? "")\n\(i.duration ?? 0)" }

    public func load(_ item: MediaItem) async {
        let key = Self.key(item)
        if let hit = cache.first(where: { $0.key == key }) { state = hit.state; return }
        state = .loading
        let result = await fetch(item)
        guard !Task.isCancelled else { return }
        state = result
        guard result != .failed else { return }  // un fallo de red sí se reintenta
        cache.append((key, result))
        if cache.count > Self.cacheLimit { cache.removeFirst() }
    }

    private struct Record: Decodable {
        var duration: Double?, plainLyrics: String?, syncedLyrics: String?, lyricsfile: String?
        var byWord: LyricsState? { lyricsfile.map(LRC.parseWords).flatMap { $0.isEmpty ? nil : .synced($0) } }
        var lyrics: LyricsState? {
            if let byWord { return byWord }
            if let lines = syncedLyrics.map(LRC.parse), !lines.isEmpty { return .synced(lines) }
            if let plain = plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty { return .plain(plain) }
            return nil
        }
    }

    private func fetch(_ item: MediaItem) async -> LyricsState {
        let seconds = item.duration.map { Int($0.rounded()) }
        var exact = [URLQueryItem(name: "track_name", value: item.title), URLQueryItem(name: "artist_name", value: item.artist ?? "")]
        if let seconds { exact.append(URLQueryItem(name: "duration", value: String(seconds))) }
        let best = await request("get", exact).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        if let words = best?.byWord { return words }
        guard !Task.isCancelled else { return .failed }
        // Sin tiempos por palabra (o con un 404) se mira si otra ficha los tiene.
        // La búsqueda responde 200 aunque no haya nada: si falla, es la red.
        guard let data = await request("search", [URLQueryItem(name: "track_name", value: Self.plainTitle(item.title)),
                                                  URLQueryItem(name: "artist_name", value: item.artist ?? "")]),
              let found = try? JSONDecoder().decode([Record].self, from: data) else { return best?.lyrics ?? .failed }
        // Otra duración es otra versión: la letra iría descolocada.
        let same = found.filter { r in item.duration.map { abs($0 - (r.duration ?? .infinity)) <= 2.5 } ?? true }
        if let words = same.lazy.compactMap(\.byWord).first { return words }
        let all = ([best].compactMap { $0 } + same).compactMap(\.lyrics)
        return all.first { if case .synced = $0 { true } else { false } } ?? all.first ?? .notFound
    }

    private func request(_ path: String, _ query: [URLQueryItem]) async -> Data? {
        var c = URLComponents(string: "https://lrclib.net/api/\(path)")!
        c.queryItems = query
        // URLComponents deja «+» sin escapar y el servidor lo leería como espacio.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try? await loader.data(from: c.url!)
    }

    /// Quita los añadidos de Spotify que no están en la base: «Canción - Remastered 2011», «Canción (feat. X)».
    static func plainTitle(_ title: String) -> String {
        var t = title
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        if let r = t.range(of: #"\s*[\(\[](feat|ft|with|con)\b.*$"#, options: [.regularExpression, .caseInsensitive]) { t = String(t[..<r.lowerBound]) }
        return t.isEmpty ? title : t
    }
}
