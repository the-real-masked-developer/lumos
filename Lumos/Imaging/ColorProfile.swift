import Foundation
import simd

/// Paramètres colorimétriques d'une émulation de pellicule.
///
/// Le profil est « cuit » dans une LUT 3D (voir `LUTBuilder`), ce qui permet
/// d'appliquer des transformations complexes en une seule passe GPU, aussi bien
/// sur le flux vidéo du viseur que sur la photo finale.
struct ColorProfile {
    /// Correction d'exposition en IL, appliquée en lumière linéaire.
    var exposure: Float = 0
    /// Balance chaud (+) / froid (−), de −1 à 1.
    var temperature: Float = 0
    /// Teinte magenta (+) / vert (−), de −1 à 1.
    var tint: Float = 0
    /// Mélangeur de couches (lignes R, G, B) appliqué en linéaire : simule
    /// la sensibilité spectrale propre à chaque émulsion.
    var mixR = SIMD3<Float>(1, 0, 0)
    var mixG = SIMD3<Float>(0, 1, 0)
    var mixB = SIMD3<Float>(0, 0, 1)
    /// Saturation (1 = neutre).
    var saturation: Float = 1
    /// Poids de conversion noir et blanc (filtre coloré). `nil` = couleur.
    var monochrome: SIMD3<Float>? = nil
    /// Gamma par couche : < 1 éclaircit la couche, > 1 l'assombrit.
    var gamma = SIMD3<Float>(1, 1, 1)
    /// Contraste : > 0 courbe en S, < 0 aplatit.
    var contrast: Float = 0
    /// Point blanc atteignable (épaule) : < 1 donne des hautes lumières « film ».
    var white: Float = 1
    /// Point noir relevé (fondu) par couche.
    var black = SIMD3<Float>(0, 0, 0)
    /// Virage des ombres / des hautes lumières (ajouts RVB).
    var shadowTint = SIMD3<Float>(0, 0, 0)
    var highlightTint = SIMD3<Float>(0, 0, 0)

    static let identity = ColorProfile()

    private static let luma = SIMD3<Float>(0.2126, 0.7152, 0.0722)

    /// Applique le profil à une couleur sRGB encodée (0…1).
    func apply(_ input: SIMD3<Float>) -> SIMD3<Float> {
        var lin = Self.srgbToLinear(input) * powf(2, exposure)

        var wb = SIMD3<Float>(1 + 0.20 * temperature, 1 - 0.15 * tint, 1 - 0.20 * temperature)
        wb /= simd_dot(wb, Self.luma)
        lin *= wb

        lin = SIMD3<Float>(simd_dot(mixR, lin), simd_dot(mixG, lin), simd_dot(mixB, lin))
        lin = simd_clamp(lin, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 4))

        var g = Self.linearToSRGB(lin)

        let l = simd_dot(g, Self.luma)
        g = SIMD3<Float>(repeating: l) + (g - SIMD3<Float>(repeating: l)) * saturation

        if let weights = monochrome {
            let w = weights / max(weights.x + weights.y + weights.z, 0.0001)
            let v = simd_dot(simd_max(g, SIMD3<Float>(repeating: 0)), w)
            g = SIMD3<Float>(repeating: v)
        }

        g = simd_max(g, SIMD3<Float>(repeating: 0))
        g = SIMD3<Float>(powf(g.x, gamma.x), powf(g.y, gamma.y), powf(g.z, gamma.z))

        if contrast >= 0 {
            let x = simd_clamp(g, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
            let s = x * x * (SIMD3<Float>(repeating: 3) - 2 * x)
            g += contrast * (s - x)
        } else {
            g = SIMD3<Float>(repeating: 0.5) + (g - SIMD3<Float>(repeating: 0.5)) * (1 + contrast)
        }

        g = SIMD3<Float>(Self.shoulder(g.x, white), Self.shoulder(g.y, white), Self.shoulder(g.z, white))

        let lum = min(max(simd_dot(g, Self.luma), 0), 1)
        g += shadowTint * ((1 - lum) * (1 - lum)) + highlightTint * (lum * lum)

        g = black + g * (SIMD3<Float>(repeating: 1) - black)
        return simd_clamp(g, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }

    /// Compression douce des hautes lumières au-delà d'un genou.
    private static func shoulder(_ x: Float, _ white: Float) -> Float {
        let knee = 0.75 * white
        guard x > knee, white > knee else { return x }
        return knee + (white - knee) * (1 - expf(-(x - knee) / (white - knee)))
    }

    static func srgbToLinear(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func f(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        return SIMD3<Float>(f(c.x), f(c.y), f(c.z))
    }

    static func linearToSRGB(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func f(_ v: Float) -> Float {
            let x = max(v, 0)
            return x <= 0.0031308 ? x * 12.92 : 1.055 * powf(x, 1 / 2.4) - 0.055
        }
        return SIMD3<Float>(f(c.x), f(c.y), f(c.z))
    }
}

/// Construit les données d'une LUT 3D (format attendu par `CIColorCube`).
enum LUTBuilder {
    static let dimension = 33

    static func cubeData(for profile: ColorProfile, dimension n: Int = LUTBuilder.dimension) -> Data {
        var values = [Float](repeating: 0, count: n * n * n * 4)
        let scale = 1 / Float(n - 1)
        var i = 0
        // Ordre imposé par Core Image : le rouge varie le plus vite, puis le vert, puis le bleu.
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let out = profile.apply(SIMD3<Float>(Float(r), Float(g), Float(b)) * scale)
                    values[i] = out.x
                    values[i + 1] = out.y
                    values[i + 2] = out.z
                    values[i + 3] = 1
                    i += 4
                }
            }
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

/// Lecteur de fichiers `.cube` (Adobe / Resolve) pour ajouter ses propres LUT.
struct CubeLUT {
    let dimension: Int
    let data: Data

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        self.init(text: text)
    }

    init?(text: String) {
        var size = 0
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var values: [Float] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.first == "LUT_3D_SIZE", parts.count > 1, let n = Int(parts[1]) {
                size = n
                values.reserveCapacity(n * n * n * 4)
            } else if parts.first == "DOMAIN_MIN", parts.count >= 4 {
                domainMin = SIMD3<Float>(Float(parts[1]) ?? 0, Float(parts[2]) ?? 0, Float(parts[3]) ?? 0)
            } else if parts.first == "DOMAIN_MAX", parts.count >= 4 {
                domainMax = SIMD3<Float>(Float(parts[1]) ?? 1, Float(parts[2]) ?? 1, Float(parts[3]) ?? 1)
            } else if parts.count >= 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                let v = (SIMD3<Float>(r, g, b) - domainMin) / simd_max(domainMax - domainMin, SIMD3<Float>(repeating: 0.0001))
                values.append(contentsOf: [v.x, v.y, v.z, 1])
            }
        }
        guard size >= 2, values.count == size * size * size * 4 else { return nil }
        dimension = size
        data = values.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
