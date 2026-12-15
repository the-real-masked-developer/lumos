import AVFoundation
import Accelerate
import CoreVideo
import ImageIO

/// Empilement de clichés RAW Bayer (astro / nuit).
///
/// Chaque pose RAW est accumulée en virgule flottante directement sur les
/// données du capteur (avant dématriçage). Le résultat est réinjecté dans le
/// DNG d'origine via `AVCapturePhotoFileDataRepresentationCustomizer` : on
/// obtient un vrai DNG, éditable sans perte dans Lightroom, avec un bruit
/// divisé par √N.
///
/// - Moyenne : réduction du bruit (ciel étoilé, scènes sombres).
/// - Éclaircir (max) : traînées d'étoiles, filés de phares.
/// - Alignement optionnel (à main levée) : estimation de la translation
///   entre poses par recherche pyramidale, appliquée par pas de 2 pixels pour
///   respecter la matrice de Bayer.
final class RawStacker {
    enum Mode {
        case mean
        case lighten
    }

    enum StackError: LocalizedError {
        case unsupportedBuffer
        case noFrames
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .unsupportedBuffer: return "Format RAW non pris en charge pour l'empilement."
            case .noFrames: return "Aucune image n'a pu être empilée."
            case .encodingFailed: return "Impossible de créer le fichier DNG."
            }
        }
    }

    let mode: Mode
    let align: Bool
    private(set) var frameCount = 0

    private var reference: AVCapturePhoto?
    private var accumulator: UnsafeMutablePointer<Float>?
    private var width = 0
    private var height = 0
    private var rowElements = 0      // éléments UInt16 par ligne (padding inclus)
    private var pixelElements = 0    // éléments utiles par ligne
    private var elementsPerPixel = 1
    private var referencePyramid: [GrayImage] = []
    private var scratch: [Float] = []

    init(mode: Mode, align: Bool) {
        self.mode = mode
        self.align = align
    }

    deinit {
        accumulator?.deallocate()
    }

    /// Ajoute une pose. À appeler depuis la file de traitement.
    func add(_ photo: AVCapturePhoto) throws {
        guard let buffer = photo.pixelBuffer else { throw StackError.unsupportedBuffer }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard !CVPixelBufferIsPlanar(buffer), let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw StackError.unsupportedBuffer
        }
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let src = base.assumingMemoryBound(to: UInt16.self)

        if reference == nil {
            width = w
            height = h
            rowElements = bytesPerRow / 2
            elementsPerPixel = max(1, (bytesPerRow / max(w, 1)) / 2)
            pixelElements = min(w * elementsPerPixel, rowElements)
            let count = rowElements * h
            let acc = UnsafeMutablePointer<Float>.allocate(capacity: count)
            vDSP_vfltu16(src, 1, acc, 1, vDSP_Length(count))
            accumulator = acc
            scratch = [Float](repeating: 0, count: rowElements)
            reference = photo
            frameCount = 1
            if align {
                referencePyramid = GrayImage.pyramid(from: src, width: w, height: h, rowElements: rowElements, elementsPerPixel: elementsPerPixel)
            }
            return
        }

        guard w == width, h == height, bytesPerRow / 2 == rowElements, let acc = accumulator else {
            throw StackError.unsupportedBuffer
        }

        var dx = 0, dy = 0
        if align, !referencePyramid.isEmpty {
            let pyramid = GrayImage.pyramid(from: src, width: w, height: h, rowElements: rowElements, elementsPerPixel: elementsPerPixel)
            let shift = GrayImage.estimateShift(reference: referencePyramid, moving: pyramid)
            // Les pyramides partent d'un binning 4×4 : on remonte à la pleine résolution
            dx = shift.dx * GrayImage.baseBinning
            dy = shift.dy * GrayImage.baseBinning
            if elementsPerPixel == 1 { // préserver la phase de la matrice de Bayer
                dx = (dx / 2) * 2
                dy = (dy / 2) * 2
            }
        }

        accumulate(src: src, into: acc, dx: dx, dy: dy)
        frameCount += 1
    }

    private func accumulate(src: UnsafePointer<UInt16>, into acc: UnsafeMutablePointer<Float>, dx: Int, dy: Int) {
        let n = Float(frameCount)
        var invN = 1 / n
        let shift = dx * elementsPerPixel
        scratch.withUnsafeMutableBufferPointer { tempBuffer in
            guard let temp = tempBuffer.baseAddress else { return }
            for y in 0..<height {
                let dst = acc + y * rowElements
                let sy = y + dy
                // Zone sans correspondance (bord après décalage) : on ajoute la moyenne courante
                func fillFallback(_ start: Int, _ count: Int) {
                    guard count > 0, mode == .mean else { return }
                    vDSP_vsma(dst + start, 1, &invN, dst + start, 1, dst + start, 1, vDSP_Length(count))
                }
                guard sy >= 0, sy < height else {
                    fillFallback(0, pixelElements)
                    continue
                }
                let srcRow = src + sy * rowElements
                let start = max(0, -shift)
                let end = min(pixelElements, pixelElements - shift)
                guard end > start else {
                    fillFallback(0, pixelElements)
                    continue
                }
                let count = end - start
                vDSP_vfltu16(srcRow + start + shift, 1, temp, 1, vDSP_Length(count))
                switch mode {
                case .mean:
                    vDSP_vadd(dst + start, 1, temp, 1, dst + start, 1, vDSP_Length(count))
                case .lighten:
                    vDSP_vmax(dst + start, 1, temp, 1, dst + start, 1, vDSP_Length(count))
                }
                fillFallback(0, start)
                fillFallback(end, pixelElements - end)
            }
        }
    }

    /// Produit le DNG final (données capteur fusionnées + métadonnées d'origine).
    func makeDNG(comment: String) throws -> Data {
        guard let reference, let acc = accumulator, let refBuffer = reference.pixelBuffer else { throw StackError.noFrames }
        let count = rowElements * height
        if mode == .mean && frameCount > 1 {
            var scale = 1 / Float(frameCount)
            vDSP_vsmul(acc, 1, &scale, acc, 1, vDSP_Length(count))
        }
        var lo: Float = 0
        var hi: Float = 65535
        vDSP_vclip(acc, 1, &lo, &hi, acc, 1, vDSP_Length(count))

        // Nouveau tampon de même format ; à défaut, on écrit dans le tampon de la pose de référence.
        var output: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         CVPixelBufferGetPixelFormatType(refBuffer),
                                         attributes as CFDictionary, &output)
        let out: CVPixelBuffer
        if status == kCVReturnSuccess, let created = output {
            CVBufferPropagateAttachments(refBuffer, created)
            out = created
        } else {
            out = refBuffer
        }
        guard CVPixelBufferLockBaseAddress(out, []) == kCVReturnSuccess else { throw StackError.encodingFailed }
        if let base = CVPixelBufferGetBaseAddress(out) {
            let dstRowElements = CVPixelBufferGetBytesPerRow(out) / 2
            let dst = base.assumingMemoryBound(to: UInt16.self)
            for y in 0..<height {
                vDSP_vfixru16(acc + y * rowElements, 1, dst + y * dstRowElements, 1, vDSP_Length(min(pixelElements, dstRowElements)))
            }
        }
        CVPixelBufferUnlockBaseAddress(out, [])

        let customizer = StackCustomizer(buffer: out, comment: comment)
        guard let data = reference.fileDataRepresentation(with: customizer) else { throw StackError.encodingFailed }
        return data
    }
}

/// Remplace les données RAW du DNG par le résultat de l'empilement.
private final class StackCustomizer: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
    let buffer: CVPixelBuffer
    let comment: String

    init(buffer: CVPixelBuffer, comment: String) {
        self.buffer = buffer
        self.comment = comment
    }

    func replacementRawPixelBuffer(for photo: AVCapturePhoto) -> CVPixelBuffer? {
        buffer
    }

    func replacementMetadata(for photo: AVCapturePhoto) -> [String: Any]? {
        var metadata = photo.metadata
        var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifUserComment as String] = comment
        metadata[kCGImagePropertyExifDictionary as String] = exif
        var tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFSoftware as String] = "Lumos"
        metadata[kCGImagePropertyTIFFDictionary as String] = tiff
        return metadata
    }
}

/// Image en niveaux de gris réduite, pour l'estimation du décalage entre poses.
struct GrayImage {
    static let baseBinning = 4

    var width: Int
    var height: Int
    var pixels: [Float]

    /// Pyramide : 1/4, 1/8, 1/16 de la résolution capteur.
    static func pyramid(from src: UnsafePointer<UInt16>, width: Int, height: Int, rowElements: Int, elementsPerPixel: Int) -> [GrayImage] {
        let b = baseBinning
        let bw = width / b, bh = height / b
        guard bw > 32, bh > 32 else { return [] }
        var pixels = [Float](repeating: 0, count: bw * bh)
        var maxValue: Float = 1
        for by in 0..<bh {
            for bx in 0..<bw {
                var sum: Float = 0
                for yy in 0..<b {
                    let row = src + (by * b + yy) * rowElements + bx * b * elementsPerPixel
                    for xx in 0..<(b * elementsPerPixel) {
                        sum += Float(row[xx])
                    }
                }
                pixels[by * bw + bx] = sum
                if sum > maxValue { maxValue = sum }
            }
        }
        // Normalisation + racine carrée : les scènes sombres restent exploitables
        let inv = 1 / maxValue
        for i in 0..<pixels.count { pixels[i] = (pixels[i] * inv).squareRoot() }
        var levels = [GrayImage(width: bw, height: bh, pixels: pixels)]
        for _ in 0..<2 {
            guard let last = levels.last, last.width > 64, last.height > 64 else { break }
            levels.append(last.halved())
        }
        return levels
    }

    func halved() -> GrayImage {
        let w = width / 2, h = height / 2
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = (2 * y) * width + 2 * x
                out[y * w + x] = 0.25 * (pixels[i] + pixels[i + 1] + pixels[i + width] + pixels[i + width + 1])
            }
        }
        return GrayImage(width: w, height: h, pixels: out)
    }

    /// Somme des écarts absolus pour un décalage donné (sur la zone centrale, un pixel sur deux).
    func sad(against other: GrayImage, dx: Int, dy: Int, margin: Int) -> Float {
        var total: Float = 0
        var y = margin
        while y < height - margin {
            let sy = y + dy
            var x = margin
            while x < width - margin {
                let sx = x + dx
                total += abs(pixels[y * width + x] - other.pixels[sy * other.width + sx])
                x += 2
            }
            y += 2
        }
        return total
    }

    /// Décalage (en pixels du niveau 0) tel que moving(x + dx, y + dy) ≈ reference(x, y).
    static func estimateShift(reference: [GrayImage], moving: [GrayImage]) -> (dx: Int, dy: Int) {
        let levels = min(reference.count, moving.count)
        guard levels > 0 else { return (0, 0) }
        var dx = 0, dy = 0
        for level in stride(from: levels - 1, through: 0, by: -1) {
            let ref = reference[level], mov = moving[level]
            let radius = level == levels - 1 ? 12 : 2
            let margin = 16 + radius + max(abs(dx), abs(dy))
            guard ref.width > 2 * margin, ref.height > 2 * margin else { continue }
            var best = (dx, dy)
            var bestScore = Float.greatestFiniteMagnitude
            for cy in (dy - radius)...(dy + radius) {
                for cx in (dx - radius)...(dx + radius) {
                    let score = ref.sad(against: mov, dx: cx, dy: cy, margin: margin)
                    if score < bestScore {
                        bestScore = score
                        best = (cx, cy)
                    }
                }
            }
            dx = best.0
            dy = best.1
            if level > 0 {
                dx *= 2
                dy *= 2
            }
        }
        return (dx, dy)
    }
}
