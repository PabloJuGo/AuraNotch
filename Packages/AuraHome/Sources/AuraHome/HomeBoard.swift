import AuraDesignSystem
import CoreGraphics
import SwiftUI

// Tarjetas de Inicio que se arrastran para colocarlas. Una sola lista ordenada: las anchas ocupan su fila y las
// pequeñas van por parejas; la que se queda sola ocupa todo el ancho.

extension HomeCard {
    public static let defaultOrder: [HomeCard] = [.media, .timer, .event, .clipboard, .usage, .shelf]
    var isWide: Bool { self == .media || self == .timer }
}

extension HomeModel {
    /// Orden completo a partir del guardado: ignora lo desconocido y lo repetido y añade al final lo que falte.
    public static func fullOrder(_ saved: [String]) -> [HomeCard] {
        var seen = Set<HomeCard>()
        return (saved.compactMap(HomeCard.init(rawValue:)) + HomeCard.defaultOrder).filter { seen.insert($0).inserted }
    }

    /// Lleva al orden completo el nuevo orden de las visibles, sin mover las ocultas (un temporizador parado, por ejemplo).
    public static func merge(_ visible: [HomeCard], into full: [HomeCard]) -> [HomeCard] {
        var next = visible.makeIterator()
        return full.map { visible.contains($0) ? next.next() ?? $0 : $0 }
    }

    public static func frames(_ cards: [HomeCard], width: CGFloat, spacing: CGFloat, heights: [HomeCard: CGFloat]) -> [HomeCard: CGRect] {
        var out: [HomeCard: CGRect] = [:], y: CGFloat = 0, i = 0
        while i < cards.count {
            let paired = !cards[i].isWide && i + 1 < cards.count && !cards[i + 1].isWide
            let row = cards[i..<(i + (paired ? 2 : 1))]
            let w = paired ? (width - spacing) / 2 : width, h = row.map { heights[$0] ?? 0 }.max() ?? 0
            for (n, card) in row.enumerated() { out[card] = CGRect(x: CGFloat(n) * (w + spacing), y: y, width: w, height: h) }
            y += h + spacing
            i += row.count
        }
        return out
    }

    /// Orden que deja el hueco de `card` más cerca del puntero. Solo depende del puntero, no del orden actual:
    /// así una tarjeta no baila entre dos sitios con el ratón quieto.
    public static func order(moving card: HomeCard, to p: CGPoint, in cards: [HomeCard], width: CGFloat, spacing: CGFloat,
                             heights: [HomeCard: CGFloat]) -> [HomeCard] {
        let rest = cards.filter { $0 != card }
        let options = (0...rest.count).map { i in Array(rest[..<i]) + [card] + rest[i...] }
        func distance(_ o: [HomeCard]) -> (CGFloat, CGFloat) {
            guard let r = frames(o, width: width, spacing: spacing, heights: heights)[card] else { return (.infinity, .infinity) }
            return (hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)), hypot(r.midX - p.x, r.midY - p.y))
        }
        return options.map { ($0, distance($0)) }.min { $0.1 < $1.1 }?.0 ?? cards
    }
}

/// Arrastre en curso. El desplazamiento va aparte: solo lo lee `Draggable`, y mover el ratón no reevalúa las tarjetas.
@MainActor @Observable final class HomeDrag {
    var card: HomeCard?
    /// Ya soltada pero aún de camino a su hueco: sigue por encima y sin recortar.
    var landing: HomeCard?
    var order: [HomeCard] = []
    var offset: CGSize = .zero
    /// Hueco del que salió: la tarjeta conserva su tamaño hasta soltarla.
    @ObservationIgnored var start: CGRect = .zero
    @ObservationIgnored let slots = HomeSlots()
}

/// Última colocación, para saber dónde se agarra y dónde se suelta. La escribe `HomeFlow` al colocar.
final class HomeSlots {
    var width: CGFloat = 0, heights: [HomeCard: CGFloat] = [:], frames: [HomeCard: CGRect] = [:]
}

private struct CardKey: LayoutValueKey { static let defaultValue: HomeCard? = nil }

struct HomeFlow: Layout {
    static let spacing = Space.sm
    let slots: HomeSlots
    let lifted: HomeCard?, start: CGRect

    private func measure(_ subviews: Subviews, _ width: CGFloat) -> (heights: [HomeCard: CGFloat], frames: [HomeCard: CGRect]) {
        var heights: [HomeCard: CGFloat] = [:]
        let cards = subviews.compactMap { $0[CardKey.self] }
        for v in subviews {
            guard let card = v[CardKey.self] else { continue }
            // Las pequeñas, siempre a media anchura: su alto no depende de dónde estén.
            heights[card] = v.sizeThatFits(ProposedViewSize(width: card.isWide ? width : (width - Self.spacing) / 2, height: nil)).height
        }
        return (heights, HomeModel.frames(cards, width: width, spacing: Self.spacing, heights: heights))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 0)).width
        guard width.isFinite else { return CGSize(width: 480, height: 0) }
        return CGSize(width: width, height: measure(subviews, width).frames.values.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(subviews, bounds.width)
        slots.width = bounds.width; slots.heights = m.heights; slots.frames = m.frames
        for v in subviews {
            guard let card = v[CardKey.self], let slot = m.frames[card] else { continue }
            let r = card == lifted ? start : slot
            v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }
}

/// Mantener y arrastrar coloca la tarjeta; un clic normal sigue siendo del contenido.
struct Draggable: ViewModifier {
    static let space = "home.board"
    let card: HomeCard, cards: [HomeCard], drag: HomeDrag
    let commit: ([HomeCard]) -> Void
    private let motion = MotionEnvironment()
    @GestureState private var active = false

    init(card: HomeCard, cards: [HomeCard], drag: HomeDrag, commit: @escaping ([HomeCard]) -> Void) {
        self.card = card; self.cards = cards; self.drag = drag; self.commit = commit
    }

    /// Más lento que cambiar de sección: aquí se sigue con la vista adónde va cada tarjeta.
    private var spring: Animation? {
        motion.value == .full ? .spring(duration: 0.35, bounce: 0.1) : Motion.animation(.switchModule, motion.value)
    }

    func body(content: Content) -> some View {
        let lifted = drag.card == card, above = lifted || drag.landing == card
        content
            // Negro opaco debajo: el vidrio transparenta y se leerían las tarjetas por las que pasa.
            .background { if above { RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AuraColor.surface.color) } }
            .contentShape(Rectangle())  // se agarra también por el hueco vacío
            .scaleEffect(lifted && motion.value == .full ? 1.03 : 1)
            .offset(lifted ? drag.offset : .zero)
            .zIndex(lifted ? 2 : above ? 1 : 0)
            .layoutValue(key: CardKey.self, value: card)
            .highPriorityGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
                    .updating($active) { _, on, _ in on = true }
                    .onChanged(moved)
                    .onEnded { _ in drop() })
            // El sistema puede cancelar el gesto sin `onEnded`: la tarjeta no debe quedarse en el aire.
            .onChange(of: active) { _, on in if !on { drop() } }
            // El `completion` de `withAnimation` salta aquí a los pocos milisegundos: se espera lo que dura el muelle.
            .task(id: drag.landing == card) {
                guard drag.landing == card, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
                if drag.landing == card { drag.landing = nil }
            }
            .accessibilityAction(named: HomeStrings.moveBefore) { step(-1) }
            .accessibilityAction(named: HomeStrings.moveAfter) { step(1) }
    }

    private func moved(_ g: DragGesture.Value) {
        let slots = drag.slots
        if drag.card == nil, let from = slots.frames[card] {
            drag.start = from; drag.order = cards; drag.offset = .zero; drag.landing = nil
            withAnimation(spring) { drag.card = card }
        }
        guard drag.card == card else { return }
        // Sin salirse por los lados: una tarjeta a todo el ancho solo sube y baja.
        let x = max(-drag.start.minX, min(slots.width - drag.start.maxX, g.translation.width))
        drag.offset = CGSize(width: x, height: g.translation.height)
        let next = HomeModel.order(moving: card, to: g.location, in: drag.order, width: slots.width, spacing: HomeFlow.spacing, heights: slots.heights)
        if next != drag.order { withAnimation(spring) { drag.order = next } }
    }

    private func drop() {
        guard drag.card == card else { return }
        withAnimation(spring) {
            commit(drag.order)
            drag.landing = card; drag.card = nil; drag.offset = .zero
        }
    }

    private func step(_ by: Int) {
        guard let i = cards.firstIndex(of: card), cards.indices.contains(i + by) else { return }
        var next = cards
        next.swapAt(i, i + by)
        withAnimation(spring) { commit(next) }
    }
}
