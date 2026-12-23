import Foundation

enum UsageStrings {
    private static func tr(_ key: String.LocalizationValue) -> String { String(localized: key) }

    static let emptyTitle = tr("Sin datos de uso")
    static let emptyMessage = tr("Abre T3 Code con algún proveedor conectado y su consumo aparecerá aquí.")
    static let reset = tr("Reiniciado")
    static func resets(_ when: String) -> String { String(localized: "Se reinicia en \(when)") }
    static func runsOut(_ when: String) -> String { String(localized: "A este ritmo, se agota en \(when)") }
    static func read(_ ago: String) -> String { String(localized: "Leído hace \(ago)") }
    static func percent(_ p: Int) -> String { String(localized: "\(p) %") }
    static func spoken(_ percent: String) -> String { String(localized: "\(percent) usado") }

    static func window(_ w: UsageWindow) -> String {
        switch w.label {
        case "Session": tr("Sesión")
        case "Weekly": tr("Semanal")
        default: w.label
        }
    }

    /// «21 min», «3 d 16 h».
    static func span(_ a: Date, _ b: Date) -> String {
        Duration.seconds(max(60, b.timeIntervalSince(a))).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}
