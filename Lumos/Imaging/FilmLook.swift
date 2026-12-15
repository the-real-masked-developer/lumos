import Foundation
import simd

/// Format d'image (rapport grand côté / petit côté). L'orientation suit celle de la photo.
enum AspectRatio: String, CaseIterable, Identifiable, Codable {
    case native = "4:3"
    case threeTwo = "3:2"
    case square = "1:1"
    case fiveFour = "5:4"
    case sixteenNine = "16:9"
    case panoramic = "65:24"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .native: return "4:3"
        case .threeTwo: return "3:2"
        case .square: return "1:1"
        case .fiveFour: return "5:4"
        case .sixteenNine: return "16:9"
        case .panoramic: return "Pano"
        }
    }

    /// Grand côté / petit côté.
    var longOverShort: CGFloat {
        switch self {
        case .native: return 4.0 / 3.0
        case .threeTwo: return 3.0 / 2.0
        case .square: return 1
        case .fiveFour: return 5.0 / 4.0
        case .sixteenNine: return 16.0 / 9.0
        case .panoramic: return 65.0 / 24.0
        }
    }

    /// Plus grand rectangle centré de ce format contenu dans `rect`.
    func crop(_ rect: CGRect) -> CGRect {
        let portrait = rect.height > rect.width
        let target = portrait ? 1 / longOverShort : longOverShort // largeur / hauteur
        var w = rect.width
        var h = w / target
        if h > rect.height {
            h = rect.height
            w = h * target
        }
        w = w.rounded(.down)
        h = h.rounded(.down)
        return CGRect(x: (rect.midX - w / 2).rounded(), y: (rect.midY - h / 2).rounded(), width: w, height: h)
    }
}

/// Cadre ajouté autour de la photo lors de l'enregistrement.
enum FrameStyle: String, CaseIterable, Identifiable, Codable {
    case none
    case thin
    case instant
    case gallery
    case exif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Sans cadre"
        case .thin: return "Liseré fin"
        case .instant: return "Instantané"
        case .gallery: return "Passe-partout"
        case .exif: return "Fiche technique"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "rectangle.dashed"
        case .thin: return "square"
        case .instant: return "rectangle.portrait.bottomhalf.filled"
        case .gallery: return "square.inset.filled"
        case .exif: return "text.below.photo"
        }
    }
}

/// Une « pellicule » : rendu couleur + caractère optique de l'appareil qui va avec.
struct FilmLook: Identifiable, Hashable {
    let id: String
    let name: String
    /// Type d'appareil évoqué (affiché sous le nom).
    let camera: String
    let iso: Int
    let summary: String
    var color: ColorProfile
    /// Teinte représentative pour l'interface.
    var swatch: SIMD3<Float>
    var grain: Float = 0
    var grainSize: Float = 1
    /// Halo rouge autour des hautes lumières (pellicules sans couche anti-halo).
    var halation: Float = 0
    /// Diffusion blanche des hautes lumières (capteurs CCD, filtres).
    var bloom: Float = 0
    var vignette: Float = 0
    /// Perte de piqué sur les bords (optiques plastique ou anciennes).
    var softness: Float = 0
    /// Aberration chromatique latérale.
    var aberration: Float = 0
    /// Intensité des fuites de lumière (0 = jamais).
    var lightLeak: Float = 0
    var dateStamp = false
    var flash = false
    var aspect: AspectRatio = .threeTwo
    var frame: FrameStyle = .none

    static func == (lhs: FilmLook, rhs: FilmLook) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension FilmLook {
    static let catalog: [FilmLook] = [
        FilmLook(
            id: "lumiere400", name: "Lumière 400", camera: "Reflex 35 mm", iso: 400,
            summary: "Pellicule portrait : peaux douces, contraste bas, tons pastel.",
            color: ColorProfile(exposure: 0.15, temperature: 0.12, tint: 0.04, saturation: 0.85,
                                gamma: SIMD3(0.98, 1.0, 1.02), contrast: -0.08, white: 0.97,
                                black: SIMD3(0.045, 0.04, 0.035),
                                shadowTint: SIMD3(-0.005, 0.008, 0.02), highlightTint: SIMD3(0.025, 0.012, -0.01)),
            swatch: SIMD3(0.93, 0.74, 0.62),
            grain: 0.25, halation: 0.12, vignette: 0.15),

        FilmLook(
            id: "soleil200", name: "Soleil 200", camera: "Compact 35 mm", iso: 200,
            summary: "La pellicule des vacances : jaunes dorés, ciel chaud, souvenirs d'été.",
            color: ColorProfile(exposure: 0.05, temperature: 0.3, saturation: 1.15,
                                gamma: SIMD3(0.96, 0.98, 1.06), contrast: 0.18, white: 0.98,
                                black: SIMD3(0.03, 0.025, 0.01),
                                shadowTint: SIMD3(0, -0.005, 0.01), highlightTint: SIMD3(0.04, 0.025, -0.03)),
            swatch: SIMD3(0.98, 0.76, 0.25),
            grain: 0.3, halation: 0.1, vignette: 0.2),

        FilmLook(
            id: "reportage100", name: "Reportage 100", camera: "Télémètre 35 mm", iso: 100,
            summary: "Couleurs retenues et tonalité dense : le rendu sobre de la photo documentaire.",
            color: ColorProfile(temperature: -0.02,
                                mixR: SIMD3(0.95, 0.05, 0), mixG: SIMD3(0.02, 0.98, 0), mixB: SIMD3(0, 0.08, 0.92),
                                saturation: 0.78, contrast: 0.28, white: 0.97,
                                black: SIMD3(0.015, 0.018, 0.022),
                                shadowTint: SIMD3(-0.01, 0.005, 0.02), highlightTint: SIMD3(0.01, 0.008, 0)),
            swatch: SIMD3(0.48, 0.52, 0.50),
            grain: 0.12, vignette: 0.12),

        FilmLook(
            id: "diapo50", name: "Diapo 50", camera: "Moyen format", iso: 50,
            summary: "Inversible saturée : verts et bleus profonds, contraste fort, idéale paysage.",
            color: ColorProfile(exposure: -0.15,
                                mixR: SIMD3(1.08, -0.06, -0.02), mixG: SIMD3(-0.04, 1.08, -0.04), mixB: SIMD3(-0.02, -0.06, 1.08),
                                saturation: 1.45, contrast: 0.45, white: 1.0,
                                black: SIMD3(0, 0, 0.01),
                                shadowTint: SIMD3(0, 0, 0.025), highlightTint: SIMD3(0.01, 0, -0.01)),
            swatch: SIMD3(0.20, 0.55, 0.85),
            grain: 0.08, vignette: 0.2),

        FilmLook(
            id: "retro64", name: "Rétro 64", camera: "Télémètre 35 mm", iso: 64,
            summary: "Inversible des années 60 : rouges profonds, bleus intenses, contraste riche.",
            color: ColorProfile(temperature: 0.05,
                                mixR: SIMD3(1.1, -0.08, -0.02), mixG: SIMD3(-0.03, 1.05, -0.02), mixB: SIMD3(0, -0.05, 1.05),
                                saturation: 1.2, gamma: SIMD3(0.95, 1.0, 1.0), contrast: 0.3, white: 0.98,
                                black: SIMD3(0.01, 0.01, 0.02),
                                shadowTint: SIMD3(0, 0, 0.015), highlightTint: SIMD3(0.015, 0.005, -0.01)),
            swatch: SIMD3(0.80, 0.15, 0.12),
            grain: 0.15, vignette: 0.2),

        FilmLook(
            id: "ville400", name: "Ville 400", camera: "Compact 35 mm", iso: 400,
            summary: "Pellicule grand public : ombres vert-cyan, rendu urbain et brut.",
            color: ColorProfile(temperature: -0.04, tint: -0.12, saturation: 1.05, contrast: 0.15, white: 0.97,
                                black: SIMD3(0.02, 0.035, 0.035),
                                shadowTint: SIMD3(-0.015, 0.02, 0.012), highlightTint: SIMD3(0.02, 0.012, -0.005)),
            swatch: SIMD3(0.35, 0.70, 0.55),
            grain: 0.3, halation: 0.08, vignette: 0.15),

        FilmLook(
            id: "cine250d", name: "Ciné 250D", camera: "Pellicule cinéma", iso: 250,
            summary: "Négatif cinéma lumière du jour : grande latitude, contraste doux, ombres froides, peaux chaudes.",
            color: ColorProfile(exposure: 0.1, temperature: 0.05, saturation: 0.82, contrast: -0.12, white: 0.95,
                                black: SIMD3(0.03, 0.035, 0.04),
                                shadowTint: SIMD3(-0.02, 0.01, 0.025), highlightTint: SIMD3(0.02, 0.01, -0.01)),
            swatch: SIMD3(0.55, 0.62, 0.66),
            grain: 0.18, halation: 0.2, vignette: 0.12),

        FilmLook(
            id: "neon800t", name: "Néon 800T", camera: "Pellicule cinéma", iso: 800,
            summary: "Équilibrée tungstène, sans anti-halo : nuits bleutées et halos rouges autour des lumières.",
            color: ColorProfile(temperature: -0.45, tint: 0.05, saturation: 1.05, contrast: 0.12, white: 0.97,
                                black: SIMD3(0.02, 0.03, 0.05),
                                shadowTint: SIMD3(-0.01, 0, 0.03), highlightTint: SIMD3(0.03, 0, -0.02)),
            swatch: SIMD3(0.95, 0.30, 0.35),
            grain: 0.35, halation: 0.7, vignette: 0.2),

        FilmLook(
            id: "noir400", name: "Noir 400", camera: "Télémètre 35 mm", iso: 400,
            summary: "Noir et blanc de reportage : noirs denses, grain marqué.",
            color: ColorProfile(monochrome: SIMD3(0.35, 0.5, 0.15), contrast: 0.45, white: 0.98,
                                black: SIMD3(0.02, 0.02, 0.02)),
            swatch: SIMD3(0.15, 0.15, 0.15),
            grain: 0.55, grainSize: 1.3, vignette: 0.2),

        FilmLook(
            id: "argent100", name: "Argent 100", camera: "Reflex 35 mm", iso: 100,
            summary: "Noir et blanc fin et doux, gris nuancés.",
            color: ColorProfile(monochrome: SIMD3(0.25, 0.6, 0.15), contrast: 0.1, white: 0.96,
                                black: SIMD3(0.05, 0.05, 0.05)),
            swatch: SIMD3(0.72, 0.72, 0.74),
            grain: 0.2, grainSize: 0.8, vignette: 0.1),

        FilmLook(
            id: "instant", name: "Instant", camera: "Appareil instantané", iso: 100,
            summary: "Photo instantanée : couleurs passées, noirs laiteux, format carré.",
            color: ColorProfile(temperature: 0.1, saturation: 0.75, contrast: -0.15, white: 0.9,
                                black: SIMD3(0.08, 0.07, 0.09),
                                shadowTint: SIMD3(0, 0.02, 0.03), highlightTint: SIMD3(0.05, 0.03, -0.02)),
            swatch: SIMD3(0.90, 0.85, 0.70),
            grain: 0.1, bloom: 0.15, vignette: 0.3, softness: 0.3,
            flash: false, aspect: .square, frame: .instant),

        FilmLook(
            id: "mini", name: "Mini", camera: "Instantané de poche", iso: 800,
            summary: "Instantané moderne : frais, net, un peu froid.",
            color: ColorProfile(temperature: -0.1, saturation: 1.1, contrast: 0.2, white: 0.95,
                                black: SIMD3(0.03, 0.03, 0.05), highlightTint: SIMD3(0, 0.01, 0.02)),
            swatch: SIMD3(0.55, 0.80, 0.95),
            grain: 0.1, bloom: 0.1, vignette: 0.1,
            aspect: .native, frame: .instant),

        FilmLook(
            id: "ccd2004", name: "CCD 2004", camera: "Compact numérique", iso: 100,
            summary: "Capteur CCD des compacts du début des années 2000 : couleurs franches, hautes lumières qui saturent.",
            color: ColorProfile(temperature: -0.12, saturation: 1.2, contrast: 0.25, white: 1.05),
            swatch: SIMD3(0.65, 0.65, 0.95),
            grain: 0.05, grainSize: 0.6, bloom: 0.35, vignette: 0.05, aberration: 0.35,
            aspect: .native),

        FilmLook(
            id: "jetable", name: "Jetable", camera: "Appareil jetable", iso: 400,
            summary: "Optique plastique et flash frontal : vignettage, douceur des bords, rendu brut.",
            color: ColorProfile(exposure: 0.1, temperature: 0.2, saturation: 1.1, contrast: 0.2, white: 0.97,
                                black: SIMD3(0.03, 0.03, 0.02)),
            swatch: SIMD3(0.95, 0.55, 0.20),
            grain: 0.4, halation: 0.15, vignette: 0.45, softness: 0.45, aberration: 0.3, lightLeak: 0.3,
            flash: true),

        FilmLook(
            id: "perime", name: "Périmé", camera: "Pellicule oubliée", iso: 200,
            summary: "Pellicule ayant dépassé sa date : dominante magenta, noirs voilés, grain marqué.",
            color: ColorProfile(temperature: 0.05, tint: 0.25, saturation: 0.8, contrast: -0.05, white: 0.92,
                                black: SIMD3(0.06, 0.03, 0.06),
                                shadowTint: SIMD3(0.02, -0.01, 0.03), highlightTint: SIMD3(0.03, 0, -0.02)),
            swatch: SIMD3(0.75, 0.45, 0.70),
            grain: 0.6, grainSize: 1.2, halation: 0.1, vignette: 0.25, lightLeak: 0.2),
    ]

    static let `default` = catalog[0]

    static func look(withID id: String) -> FilmLook? { catalog.first { $0.id == id } }
}
