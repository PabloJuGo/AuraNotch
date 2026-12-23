import Foundation
import Observation

/// Un límite de un proveedor (sesión, semana, un modelo concreto…).
public struct UsageWindow: Equatable, Sendable, Identifiable {
    public let id: String, kind: String?, label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let duration: TimeInterval?

    public init(id: String, kind: String?, label: String, usedPercent: Double, resetsAt: Date?, duration: TimeInterval?) {
        self.id = id; self.kind = kind; self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.duration = duration
    }

    /// T3 Code guarda la última lectura: si el límite ya se ha reiniciado desde entonces, lo gastado vuelve a 0.
    public func used(at now: Date) -> Double { hasReset(at: now) ? 0 : min(max(usedPercent, 0), 100) }
    public func hasReset(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }

    /// Parte del periodo ya transcurrida (0…1): si lo gastado va por delante, el ritmo no aguanta hasta el reinicio.
    public func elapsed(at now: Date) -> Double? {
        guard let resetsAt, let duration, duration > 0, resetsAt > now else { return nil }
        return min(max(1 - resetsAt.timeIntervalSince(now) / duration, 0), 1)
    }

    /// Cuándo se agota si se sigue gastando igual; nil si llega al reinicio o aún es pronto para extrapolar.
    /// `read` es el momento de la lectura: lo gastado corresponde a entonces, no a ahora.
    public func runsOut(read: Date) -> Date? {
        guard let resetsAt, let duration, let e = elapsed(at: read), e >= 0.05, usedPercent > 0, usedPercent < 100 else { return nil }
        let out = read.addingTimeInterval((100 - usedPercent) / usedPercent * e * duration)
        return out < resetsAt ? out : nil
    }
}

public struct ProviderUsage: Equatable, Sendable, Identifiable {
    public let id: String, name: String, plan: String?
    public let checkedAt: Date?
    public let windows: [UsageWindow]
    /// El límite que manda en el día a día: el de sesión, o el primero que haya.
    public var main: UsageWindow? { windows.first { $0.kind == "session" } ?? windows.first }
}

/// Lee los límites que T3 Code deja en `~/.t3/caches/<proveedor>.json`. Solo lectura, sin red y sin tocar credenciales.
/// shortcut: formato interno de T3 Code sin contrato; si cambia, el proveedor desaparece del panel hasta actualizar esto.
public enum UsageReader {
    public static let directory = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/caches")

    private struct File: Decodable {
        struct Auth: Decodable { var label: String? }
        struct Limits: Decodable { var checkedAt: String?, windows: [Window]? }
        struct Window: Decodable { var id: String, kind: String?, label: String?, usedPercent: Double, resetsAt: String?, windowDurationMins: Double? }
        var displayName: String?, enabled: Bool?, auth: Auth?, usageLimits: Limits?
    }

    public static func parse(_ data: Data, id: String) -> ProviderUsage? {
        guard let f = try? JSONDecoder().decode(File.self, from: data), f.enabled != false,
              let limits = f.usageLimits, let windows = limits.windows, !windows.isEmpty else { return nil }
        return ProviderUsage(id: id, name: f.displayName ?? id, plan: f.auth?.label, checkedAt: limits.checkedAt.flatMap(date),
                             windows: windows.map { UsageWindow(id: $0.id, kind: $0.kind, label: $0.label ?? $0.id, usedPercent: $0.usedPercent,
                                                                resetsAt: $0.resetsAt.flatMap(date), duration: $0.windowDurationMins.map { $0 * 60 }) })
    }

    private static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }

    /// Los proveedores con más gasto en algún límite, primero.
    public static func read(_ dir: URL = directory, now: Date = Date()) -> [ProviderUsage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        func peak(_ p: ProviderUsage) -> Double { p.windows.map { $0.used(at: now) }.max() ?? 0 }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { f in (try? Data(contentsOf: f)).flatMap { parse($0, id: f.deletingPathExtension().lastPathComponent) } }
            .sorted { (-peak($0), $0.name) < (-peak($1), $1.name) }
    }
}

@MainActor @Observable
public final class UsageService {
    public private(set) var providers: [ProviderUsage] = []
    @ObservationIgnored private let read: @Sendable () -> [ProviderUsage]

    public init(read: @escaping @Sendable () -> [ProviderUsage] = { UsageReader.read() }) { self.read = read }

    /// Relee fuera del hilo principal. Sin vigilancia de archivos: solo se llama con el panel abierto.
    public func refresh() {
        Task {
            let fresh = await Task.detached(priority: .userInitiated) { [read] in read() }.value
            if fresh != providers { providers = fresh }
        }
    }
}
