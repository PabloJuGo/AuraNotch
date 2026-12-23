import SwiftUI

extension View {
    /// Liquid Glass para controles y tarjetas (nunca para el fondo del panel, que es negro como el notch).
    /// `clear` deja ver la luz que haya detrás. Antes de macOS 26, o con un SDK anterior, un relleno con el mismo contorno.
    @ViewBuilder public func auraGlass<S: InsettableShape>(_ shape: S, tint: Color? = nil, clear: Bool = false, interactive: Bool = true) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            // Oscuro forzado: el panel es negro también con el sistema en claro.
            glassEffect((clear ? Glass.clear : .regular).tint(tint).interactive(interactive), in: shape).environment(\.colorScheme, .dark)
        } else {
            solidGlass(shape, tint: tint, clear: clear)
        }
        #else
        solidGlass(shape, tint: tint, clear: clear)
        #endif
    }

    private func solidGlass<S: InsettableShape>(_ shape: S, tint: Color?, clear: Bool) -> some View {
        background(shape.fill(clear ? .clear : tint ?? AuraColor.elevatedSurface.color)).overlay(shape.strokeBorder(rim, lineWidth: 0.5))
    }

    /// Tarjeta de vidrio. Sobre negro no hay nada que refractar, así que lleva detrás su propia luz, neutra: el color queda para iconos y datos.
    /// `light` añade otra encima (el reflejo de la portada).
    public func auraCard<Light: View>(hovering: Bool = false, @ViewBuilder light: () -> Light = { EmptyView() }) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        return background {
            ZStack {
                ZStack {
                    LinearGradient(stops: [.init(color: .white.opacity(0.17), location: 0), .init(color: .white.opacity(0.05), location: 0.5),
                                           .init(color: .white.opacity(0.10), location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Color.white.opacity(hovering ? 0.06 : 0)
                    light()
                }
                .clipShape(shape)
                Color.clear.auraGlass(shape, clear: true, interactive: false)
                shape.strokeBorder(rim, lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Filo de luz: brilla arriba a la izquierda y vuelve abajo a la derecha, como un canto de vidrio.
private let rim = LinearGradient(stops: [.init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0.06), location: 0.4),
                                         .init(color: .white.opacity(0.04), location: 0.65), .init(color: .white.opacity(0.24), location: 1)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
