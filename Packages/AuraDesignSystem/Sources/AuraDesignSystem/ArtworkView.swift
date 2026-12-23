import AppKit
import CoreImage
import SwiftUI

/// Portada con fundido al cambiar. Vista propia para que SwiftUI no vuelva a decodificar la imagen si `data` no cambia.
public struct ArtworkView: View {
    let data: Data?
    let size: CGFloat, radius: CGFloat

    public init(data: Data?, size: CGFloat, radius: CGFloat) { self.data = data; self.size = size; self.radius = radius }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if let image = data.flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFill().id(data).transition(.opacity)
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.36)).foregroundStyle(AuraColor.secondaryText.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AuraColor.pressedSurface.color)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size).clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .animation(.easeInOut(duration: 0.35), value: data)
        .accessibilityHidden(true)
    }
}

/// Luz que desprende la portada. Imagen ya difuminada: un `.blur` en vivo doblaba la CPU de abrir el panel (medido).
public struct ArtworkGlow: View {
    let data: Data?
    let halo: Bool
    /// - Parameter halo: `true` se desvanece hacia fuera (detrás de la portada); `false` llena todo su rectángulo.
    public init(data: Data?, halo: Bool) { self.data = data; self.halo = halo }

    public var body: some View {
        ZStack {
            if let light = ArtworkLight.of(data) {
                Image(decorative: halo ? light.halo : light.wash, scale: 1).resizable()
                    .id(data).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: data)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Colores de una portada, calculados una vez por imagen.
public final class ArtworkLight {
    let wash: CGImage, halo: CGImage
    /// Color medio avivado: sirve para teñir vidrio y resplandores sobre negro.
    public let color: NSColor
    private init(wash: CGImage, halo: CGImage, color: NSColor) { self.wash = wash; self.halo = halo; self.color = color }

    @MainActor private static let cache: NSCache<NSData, ArtworkLight> = { let c = NSCache<NSData, ArtworkLight>(); c.countLimit = 8; return c }()

    @MainActor public static func of(_ data: Data?) -> ArtworkLight? {
        guard let data else { return nil }
        if let hit = cache.object(forKey: data as NSData) { return hit }
        guard let full = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let small = shrink(full, to: 64), let one = shrink(small, to: 1), let c = NSBitmapImageRep(cgImage: one).colorAt(x: 0, y: 0),
              let wash = blurred(small, sigma: 14, margin: 0), let halo = blurred(small, sigma: 9, margin: haloMargin) else { return nil }
        // Una portada gris se queda gris: no se le inventa un tono.
        let color = NSColor(deviceHue: c.hueComponent, saturation: min(c.saturationComponent * 1.5, 0.85), brightness: 1, alpha: 1)
        let light = ArtworkLight(wash: wash, halo: halo, color: color)
        cache.setObject(light, forKey: data as NSData)
        return light
    }

    /// Margen del halo respecto a los 64 px de la portada: la vista lo compensa con `haloScale`.
    private static let haloMargin: CGFloat = 28
    public static let haloScale: CGFloat = (64 + 2 * haloMargin) / 64

    private static func blurred(_ image: CGImage, sigma: Double, margin: CGFloat) -> CGImage? {
        let source = CIImage(cgImage: image).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
        // Sin margen se extienden los bordes para que no se oscurezcan.
        let out = (margin == 0 ? source.clampedToExtent() : source).applyingGaussianBlur(sigma: sigma)
        return CIContext().createCGImage(out, from: source.extent.insetBy(dx: -margin, dy: -margin))
    }

    private static func shrink(_ image: CGImage, to side: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }
}
