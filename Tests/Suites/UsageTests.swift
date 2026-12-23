import AuraCore
import AuraUsage
import Foundation

/// Lectura de los límites que guarda T3 Code: archivos temporales propios, nunca los reales.
@MainActor func runUsageSuite(_ t: SelfCheck) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    func file(_ name: String, used: Double, reset: Date, enabled: Bool = true) -> Data {
        Data("""
        {"displayName":"\(name)","enabled":\(enabled),"auth":{"label":"Plan","email":"x@example.com"},"usageLimits":{"checkedAt":"\(now.formatted(iso))",
        "windows":[{"id":"five_hour","kind":"session","label":"Session","usedPercent":\(used),"resetsAt":"\(reset.formatted(iso))"},{"id":"w","label":"Weekly","usedPercent":120}]}}
        """.utf8)
    }
    let p = UsageReader.parse(file("Claude", used: 17, reset: now.addingTimeInterval(60)), id: "claude")
    t.expect(p?.name == "Claude" && p?.plan == "Plan" && p?.checkedAt == now && p?.windows.count == 2, "uso: proveedor leído")
    t.expect(p?.windows[0].used(at: now) == 17 && p?.windows[1].used(at: now) == 100, "uso: porcentaje, acotado a 100")
    t.expect(p?.windows[0].used(at: now.addingTimeInterval(61)) == 0, "uso: límite ya reiniciado vuelve a 0")
    // Ventana de 5 h leída a la mitad: con 80 % gastado quedan 37,5 min; con 40 % se llega al reinicio.
    func window(_ used: Double, left: TimeInterval) -> UsageWindow {
        UsageWindow(id: "s", kind: "session", label: "Session", usedPercent: used, resetsAt: now.addingTimeInterval(left), duration: 18_000)
    }
    let weekly = Data(#"{"usageLimits":{"windows":[{"id":"s","kind":"session","usedPercent":1},{"id":"w","kind":"weekly","usedPercent":9},{"id":"m","kind":"weekly","usedPercent":3}]}}"#.utf8)
    t.expect(UsageReader.parse(weekly, id: "x")?.main?.id == "w" && p?.main?.id == "five_hour", "uso: el principal es el semanal; sin él, el primero")
    t.expect(window(80, left: 9_000).elapsed(at: now) == 0.5, "uso: tiempo transcurrido")
    t.expect(window(80, left: 9_000).runsOut(read: now).map { abs($0.timeIntervalSince(now) - 2_250) < 1 } == true, "uso: se agota antes del reinicio")
    t.expect(window(40, left: 9_000).runsOut(read: now) == nil && window(3, left: 17_900).runsOut(read: now) == nil, "uso: llega bien, o es pronto para saberlo")
    t.expect(UsageReader.parse(file("X", used: 1, reset: now, enabled: false), id: "x") == nil, "uso: proveedor desactivado fuera")
    t.expect(UsageReader.parse(Data(#"{"displayName":"X","usageLimits":{"windows":[]}}"#.utf8), id: "x") == nil, "uso: sin límites, fuera")
    t.expect(UsageReader.parse(Data("basura".utf8), id: "x") == nil, "uso: archivo ilegible, fuera")

    let dir = FileManager.default.temporaryDirectory.appending(path: "aura-usage-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    t.expect(UsageReader.read(dir).isEmpty, "uso: sin T3 Code no hay proveedores")
    try? FileManager.default.createDirectory(at: dir.appending(path: "npm"), withIntermediateDirectories: true)
    try? file("Claude", used: 17, reset: now.addingTimeInterval(60)).write(to: dir.appending(path: "claude.json"))
    try? Data("{".utf8).write(to: dir.appending(path: "roto.json"))
    t.expect(UsageReader.read(dir, now: now).map(\.id) == ["claude"], "uso: ignora carpetas y archivos rotos")
}
