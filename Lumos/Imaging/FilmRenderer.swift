import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Chaîne de traitement « argentique » entièrement sur GPU (Core Image).
///
/// Ordre des opérations, du plus « optique » au plus « chimique » :
/// recadrage → douceur des bords → aberration chromatique → émulsion (LUT 3D)
/// → halo / diffusion → fuite de lumière → vignettage → grain → date incrustée.
final class FilmRenderer {
    static let shared = FilmRenderer()

    struct Options {
        var aspect: AspectRatio
        var dateStamp = false
        var date = Date()
        /// Graine des effets aléatoires (fuites de lumière).
        var seed: UInt64 = 1
        /// Décalage du grain : varier à chaque image pour animer le grain dans le viseur.
        var grainOffset: CGPoint = .zero
        var lightLeaks = true
    }

    private let lock = NSLock()
    private var cubes: [String: Data] = [:]
    private var stampCache: (key: String, image: CIImage)?

    func cubeData(for look: FilmLook) -> Data {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cubes[look.id] { return cached }
        let data: Data
        if let url = Bundle.main.url(forResource: look.id, withExtension: "cube"), let cube = CubeLUT(url: url),
           cube.dimension == LUTBuilder.dimension {
            data = cube.data // une vraie LUT fournie dans le bundle remplace le profil paramétrique
        } else {
            data = LUTBuilder.cubeData(for: look.color)
        }
        cubes[look.id] = data
        return data
    }

    /// Pré-calcule les LUT (évite un à-coup lors du premier changement de pellicule).
    func warmUp(_ looks: [FilmLook]) {
        for look in looks { _ = cubeData(for: look) }
    }

    func render(_ input: CIImage, look: FilmLook, options: Options) -> CIImage {
        var image = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
        let crop = options.aspect.crop(image.extent)
        image = image.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let extent = image.extent
        let shortSide = min(extent.width, extent.height)
        let unit = shortSide / 1000 // les réglages sont exprimés pour une image de 1000 px de petit côté
        let center = CGPoint(x: extent.midX, y: extent.midY)
        let diagonal = hypot(extent.width, extent.height)

        // 1. Douceur des bords
        if look.softness > 0 {
            let blurred = image.clampedToExtent()
                .applyingGaussianBlur(sigma: Double(3.5 * unit * CGFloat(look.softness)))
                .cropped(to: extent)
            let mask = CIFilter.radialGradient()
            mask.center = center
            mask.radius0 = Float(shortSide * 0.28)
            mask.radius1 = Float(diagonal * 0.55)
            mask.color0 = CIColor(red: 0, green: 0, blue: 0)
            mask.color1 = CIColor(red: 1, green: 1, blue: 1)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = blurred
            blend.backgroundImage = image
            blend.maskImage = mask.outputImage?.cropped(to: extent)
            image = blend.outputImage ?? image
        }

        // 2. Aberration chromatique latérale (rouge agrandi, bleu réduit)
        if look.aberration > 0 {
            let amount = CGFloat(look.aberration) * 0.004
            image = chromaticAberration(image, amount: amount, center: center, extent: extent)
        }

        // 3. Émulsion : LUT 3D appliquée en sRGB
        let cube = CIFilter.colorCubeWithColorSpace()
        cube.inputImage = image
        cube.cubeDimension = Float(LUTBuilder.dimension)
        cube.cubeData = cubeData(for: look)
        cube.colorSpace = RenderContext.sRGB
        image = cube.outputImage ?? image

        // 4. Halo (halation) et diffusion (bloom)
        if look.halation > 0 || look.bloom > 0 {
            let highlights = highlightMask(image)
            if look.halation > 0 {
                let k = CGFloat(look.halation)
                let glow = highlights.clampedToExtent()
                    .applyingGaussianBlur(sigma: Double(14 * unit))
                    .cropped(to: extent)
                image = screen(tint(glow, r: 1.0 * k, g: 0.22 * k, b: 0.08 * k), over: image)
            }
            if look.bloom > 0 {
                let k = CGFloat(look.bloom)
                let glow = highlights.clampedToExtent()
                    .applyingGaussianBlur(sigma: Double(9 * unit))
                    .cropped(to: extent)
                image = screen(tint(glow, r: 0.9 * k, g: 0.9 * k, b: 0.85 * k), over: image)
            }
        }

        // 5. Fuite de lumière
        if look.lightLeak > 0 && options.lightLeaks {
            var rng = SplitMix64(seed: options.seed)
            if rng.unit() < CGFloat(0.35 + 0.65 * look.lightLeak) {
                image = lightLeak(image, extent: extent, strength: CGFloat(look.lightLeak), rng: &rng)
            }
        }

        // 6. Vignettage (multiplication en lumière linéaire, comme un vrai objectif)
        if look.vignette > 0 {
            let k = CGFloat(look.vignette)
            let gradient = CIFilter.radialGradient()
            gradient.center = center
            gradient.radius0 = Float(diagonal * 0.18)
            gradient.radius1 = Float(diagonal * 0.62)
            gradient.color0 = CIColor(red: 1, green: 1, blue: 1)
            gradient.color1 = CIColor(red: 1 - 0.85 * k, green: 1 - 0.85 * k, blue: 1 - 0.85 * k)
            let multiply = CIFilter.multiplyCompositing()
            multiply.inputImage = gradient.outputImage?.cropped(to: extent)
            multiply.backgroundImage = image
            image = multiply.outputImage ?? image
        }

        // 7. Grain
        if look.grain > 0 {
            image = addGrain(image, amount: CGFloat(look.grain), size: CGFloat(look.grainSize) * max(unit, 0.5), offset: options.grainOffset, extent: extent)
        }

        // 8. Date incrustée
        if options.dateStamp, let stamp = dateStamp(for: options.date, height: shortSide * 0.035) {
            let margin = shortSide * 0.045
            let positioned = stamp.transformed(by: CGAffineTransform(
                translationX: extent.maxX - stamp.extent.width - margin * 1.6,
                y: extent.minY + margin))
            image = positioned.composited(over: image)
        }

        return image.cropped(to: extent)
    }

    // MARK: - Effets

    private func chromaticAberration(_ image: CIImage, amount: CGFloat, center: CGPoint, extent: CGRect) -> CIImage {
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha: CGFloat) -> CIImage {
            let m = CIFilter.colorMatrix()
            m.inputImage = image
            m.rVector = CIVector(x: r, y: 0, z: 0, w: 0)
            m.gVector = CIVector(x: 0, y: g, z: 0, w: 0)
            m.bVector = CIVector(x: 0, y: 0, z: b, w: 0)
            m.aVector = CIVector(x: 0, y: 0, z: 0, w: alpha)
            return m.outputImage ?? image
        }
        func scaled(_ img: CIImage, _ s: CGFloat) -> CIImage {
            let t = CGAffineTransform(translationX: center.x, y: center.y)
                .scaledBy(x: s, y: s)
                .translatedBy(x: -center.x, y: -center.y)
            return img.clampedToExtent().transformed(by: t).cropped(to: extent)
        }
        let red = scaled(channel(1, 0, 0, alpha: 0), 1 + amount)
        let green = channel(0, 1, 0, alpha: 1)
        let blue = scaled(channel(0, 0, 1, alpha: 0), 1 - amount)
        let add1 = CIFilter.additionCompositing()
        add1.inputImage = red
        add1.backgroundImage = green
        let add2 = CIFilter.additionCompositing()
        add2.inputImage = blue
        add2.backgroundImage = add1.outputImage
        return add2.outputImage?.cropped(to: extent) ?? image
    }

    /// Masque des hautes lumières (luminance passée dans une courbe à seuil doux).
    private func highlightMask(_ image: CIImage) -> CIImage {
        let luma = CIFilter.colorMatrix()
        luma.inputImage = image
        let w = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        luma.rVector = w
        luma.gVector = w
        luma.bVector = w
        luma.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        let curve = CIFilter.toneCurve()
        curve.inputImage = luma.outputImage
        curve.point0 = CGPoint(x: 0, y: 0)
        curve.point1 = CGPoint(x: 0.55, y: 0)
        curve.point2 = CGPoint(x: 0.75, y: 0.12)
        curve.point3 = CGPoint(x: 0.9, y: 0.55)
        curve.point4 = CGPoint(x: 1, y: 1)
        return curve.outputImage ?? image
    }

    private func tint(_ image: CIImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CIImage {
        let m = CIFilter.colorMatrix()
        m.inputImage = image
        m.rVector = CIVector(x: r, y: 0, z: 0, w: 0)
        m.gVector = CIVector(x: g, y: 0, z: 0, w: 0)
        m.bVector = CIVector(x: b, y: 0, z: 0, w: 0)
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return m.outputImage ?? image
    }

    private func screen(_ top: CIImage, over background: CIImage) -> CIImage {
        let f = CIFilter.screenBlendMode()
        f.inputImage = top
        f.backgroundImage = background
        return f.outputImage ?? background
    }

    private func lightLeak(_ image: CIImage, extent: CGRect, strength: CGFloat, rng: inout SplitMix64) -> CIImage {
        let side = Int(rng.next() % 4)
        let t = 0.15 + 0.7 * rng.unit()
        let point: CGPoint
        switch side {
        case 0: point = CGPoint(x: extent.minX, y: extent.minY + t * extent.height)
        case 1: point = CGPoint(x: extent.maxX, y: extent.minY + t * extent.height)
        case 2: point = CGPoint(x: extent.minX + t * extent.width, y: extent.minY)
        default: point = CGPoint(x: extent.minX + t * extent.width, y: extent.maxY)
        }
        let palette: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.42, 0.10), (1.0, 0.22, 0.12), (1.0, 0.62, 0.18), (0.95, 0.25, 0.45)]
        let c = palette[Int(rng.next() % UInt64(palette.count))]
        let k = (0.55 + 0.45 * rng.unit()) * strength
        let radius = min(extent.width, extent.height) * (0.45 + 0.45 * rng.unit())
        let gradient = CIFilter.radialGradient()
        gradient.center = point
        gradient.radius0 = Float(radius * 0.05)
        gradient.radius1 = Float(radius)
        gradient.color0 = CIColor(red: c.0 * k, green: c.1 * k, blue: c.2 * k)
        gradient.color1 = CIColor(red: 0, green: 0, blue: 0)
        guard let leak = gradient.outputImage?.cropped(to: extent) else { return image }
        return screen(leak, over: image)
    }

    private func addGrain(_ image: CIImage, amount: CGFloat, size: CGFloat, offset: CGPoint, extent: CGRect) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return image }
        let scale = max(1, 1.4 * size)
        let grain = noise
            .transformed(by: CGAffineTransform(translationX: offset.x, y: offset.y))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: extent)
        // Bruit monochrome centré sur 0,5 : neutre en mode « incrustation ».
        let a = 0.32 * amount
        let m = CIFilter.colorMatrix()
        m.inputImage = grain
        let v = CIVector(x: a / 3, y: a / 3, z: a / 3, w: 0)
        m.rVector = v
        m.gVector = v
        m.bVector = v
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.biasVector = CIVector(x: 0.5 - a / 2, y: 0.5 - a / 2, z: 0.5 - a / 2, w: 1)
        let overlay = CIFilter.overlayBlendMode()
        overlay.inputImage = m.outputImage
        overlay.backgroundImage = image
        return overlay.outputImage ?? image
    }

    private func dateStamp(for date: Date, height: CGFloat) -> CIImage? {
        let text = DateStamp.text(for: date)
        let key = "\(text)-\(Int(height))"
        lock.lock()
        if let cached = stampCache, cached.key == key {
            lock.unlock()
            return cached.image
        }
        lock.unlock()
        guard let image = DateStamp.image(text: text, height: height) else { return nil }
        lock.lock()
        stampCache = (key, image)
        lock.unlock()
        return image
    }
}

/// Date orange façon compact des années 90 (« '98 12 15 »).
enum DateStamp {
    static func text(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let year = (c.year ?? 2000) % 100
        return String(format: "'%02d %2d %2d", year, c.month ?? 1, c.day ?? 1)
    }

    static func image(text: String, height: CGFloat) -> CIImage? {
        let fontSize = max(8, height)
        let font = UIFont(name: "DBLCDTempBlack", size: fontSize)
            ?? UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let color = UIColor(red: 1.0, green: 0.56, blue: 0.16, alpha: 0.92)
        let shadow = NSShadow()
        shadow.shadowColor = UIColor(red: 1.0, green: 0.35, blue: 0.05, alpha: 0.9)
        shadow.shadowBlurRadius = fontSize * 0.35
        shadow.shadowOffset = .zero
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .shadow: shadow, .kern: fontSize * 0.08]
        let string = NSAttributedString(string: text, attributes: attributes)
        let bounds = string.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin], context: nil)
        let pad = fontSize * 0.5
        let size = CGSize(width: ceil(bounds.width + pad * 2), height: ceil(bounds.height + pad * 2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        guard let cg = rendered.cgImage else { return nil }
        return CIImage(cgImage: cg)
    }
}
