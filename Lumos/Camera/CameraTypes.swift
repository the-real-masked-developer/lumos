import AVFoundation
import CoreGraphics

/// Un objectif physique de l'iPhone.
struct Lens: Identifiable, Hashable {
    enum Kind: Int {
        case ultraWide, wide, telephoto, front
    }

    let id: String // uniqueID du AVCaptureDevice
    let kind: Kind
    /// Grossissement relatif au grand-angle principal (1×).
    let zoom: Double

    var isFront: Bool { kind == .front }

    var label: String {
        if kind == .front { return "Selfie" }
        let z = (zoom * 2).rounded() / 2
        if z == z.rounded() { return "\(Int(z))×" }
        return String(format: "%.1f×", z).replacingOccurrences(of: "0.", with: ".")
    }
}

/// Limites matérielles de l'objectif actif.
struct DeviceCapabilities: Equatable {
    var minISO: Float = 32
    var maxISO: Float = 3072
    var minShutter: Double = 1.0 / 20000
    var maxShutter: Double = 1.0 / 3
    var minBias: Float = -8
    var maxBias: Float = 8
    var maxWhiteBalanceGain: Float = 4
    var minZoom: CGFloat = 1
    var maxZoom: CGFloat = 10
    var supportsManualFocus = true
    /// Distance minimale de mise au point, en millimètres (0 si inconnue).
    var minimumFocusDistance = 0
    var hasFlash = false
    var supportsProRAW = false
    var supportsBayerRAW = false
    var proRAWEnabled = false
    /// Résolutions disponibles en mégapixels (ex. [12, 24, 48]).
    var megapixelOptions: [Int] = [12]
    var maxBracketCount = 3
}

/// Valeurs mesurées en direct (affichées dans le viseur Pro).
struct ExposureReadout: Equatable {
    var iso: Float = 0
    var shutter: Double = 0
    /// Écart de la mesure par rapport à l'exposition cible, en IL.
    var meterOffset: Float = 0
    var bias: Float = 0
    var lensPosition: Float = 0
    var temperature: Float = 0
    var tint: Float = 0
    var zoom: CGFloat = 1
}

/// Réglages manuels du mode Pro. Chaque paramètre peut rester automatique.
struct ManualControls: Equatable {
    var isoAuto = true
    var iso: Float = 100
    var shutterAuto = true
    var shutter: Double = 1.0 / 125
    var bias: Float = 0
    var focusAuto = true
    var lensPosition: Float = 0.8
    var whiteBalanceAuto = true
    var temperature: Float = 5500
    var tint: Float = 0
    /// Vitesse la plus lente autorisée en automatique (sport : 1/1000 s).
    var autoShutterLimit: Double? = nil
}

enum PhotoFormat: String, CaseIterable, Identifiable {
    case heif
    case raw
    case rawPlusHEIF

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heif: return "HEIF"
        case .raw: return "RAW"
        case .rawPlusHEIF: return "RAW+HEIF"
        }
    }

    var isRAW: Bool { self != .heif }
}

struct CaptureOptions {
    var format: PhotoFormat = .heif
    /// ProRAW (si disponible) plutôt que RAW Bayer natif.
    var preferProRAW = true
    var flash: AVCaptureDevice.FlashMode = .off
    var megapixels = 12
    var priority: AVCapturePhotoOutput.QualityPrioritization = .balanced
    /// Forcer le JPEG pour la photo traitée (sinon HEIF).
    var jpeg = false
}

/// Une image produite par une prise de vue.
struct CapturedImage {
    var data: Data
    var isRAW: Bool
    var isProRAW: Bool
    var metadata: [String: Any]
}

enum CameraError: LocalizedError {
    case notConfigured
    case rawUnavailable
    case captureFailed

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "L'appareil photo n'est pas prêt."
        case .rawUnavailable: return "Le RAW n'est pas disponible avec cet objectif."
        case .captureFailed: return "La prise de vue a échoué."
        }
    }
}

extension CMTime {
    init(secondsValue: Double) {
        self = CMTime(seconds: secondsValue, preferredTimescale: 1_000_000_000)
    }
}

enum ShutterFormatter {
    /// 0,004 → « 1/250 », 2 → « 2" »
    static func string(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 0.95 {
            let rounded = (seconds * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded))\"" : String(format: "%.1f\"", rounded)
        }
        let denominator = 1 / seconds
        let standard: [Double] = [2, 3, 4, 5, 6, 8, 10, 13, 15, 20, 25, 30, 40, 50, 60, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800, 16000, 20000, 25000, 32000]
        let nearest = standard.min { abs(log($0 / denominator)) < abs(log($1 / denominator)) } ?? denominator.rounded()
        return "1/\(Int(nearest))"
    }
}
