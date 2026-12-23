import AuraCore
import SwiftUI

extension NotchModule {
    /// SF Symbol de cada módulo.
    public var symbolName: String {
        switch self {
        case .home: "house"
        case .media: "music.note"
        case .shelf: "tray"
        case .calendar: "calendar"
        case .widgets: "square.grid.2x2"
        case .clipboard: "doc.on.clipboard"
        case .usage: "gauge.with.dots.needle.33percent"
        }
    }
}

extension NotchModule {
    /// Color propio: distingue de un vistazo cada tarjeta y la pastilla de navegación. Con un tema elegido, manda el tema.
    public var tint: Color {
        switch self {
        case .home: Color(white: 0.75)
        case .media: Color(red: 1.0, green: 0.36, blue: 0.52)
        case .shelf: Color(red: 0.25, green: 0.72, blue: 0.98)
        case .calendar: Color(red: 1.0, green: 0.40, blue: 0.36)
        case .widgets: Color(red: 0.35, green: 0.84, blue: 0.50)
        case .clipboard: Color(red: 1.0, green: 0.70, blue: 0.28)
        case .usage: Color(red: 0.68, green: 0.54, blue: 1.0)
        }
    }
}

/// Navegación discreta entre módulos. Tab recorre los botones (con Full Keyboard Access);
/// flechas izquierda/derecha cambian la selección. VoiceOver: grupo «Módulos», cada botón
/// con su nombre y el rasgo «seleccionado».
public struct ModuleNavBar: View {
    let modules: [NotchModule]
    let selection: NotchModule
    let onSelect: (NotchModule) -> Void
    private let motion = MotionEnvironment()
    @Environment(\.auraAccent) private var accent
    @Namespace private var pill

    public init(modules: [NotchModule] = NotchModule.allCases, selection: NotchModule,
                onSelect: @escaping (NotchModule) -> Void) {
        self.modules = modules; self.selection = selection; self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(modules, id: \.self) { m in
                Button { onSelect(m) } label: {
                    Image(systemName: m.symbolName).imageScale(.medium)
                }
                .buttonStyle(AuraButtonStyle(emphasis: m == selection ? .primary : .secondary))
                .background {
                    // Una sola pastilla de vidrio que se desliza hasta el módulo elegido.
                    if m == selection {
                        Color.clear.auraGlass(Capsule(), tint: accent?.opacity(0.55) ?? .white.opacity(0.22))
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .help(Strings.moduleTitle(m))
                .accessibilityLabel(Strings.moduleTitle(m))
                .accessibilityAddTraits(m == selection ? .isSelected : [])
            }
        }
        .animation(Motion.animation(.switchModule, motion.value), value: selection)
        .onMoveCommand { dir in
            guard let i = modules.firstIndex(of: selection) else { return }
            switch dir {
            case .left where i > 0: onSelect(modules[i - 1])
            case .right where i < modules.count - 1: onSelect(modules[i + 1])
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.moduleNavigation)
    }
}
