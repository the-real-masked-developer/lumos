import CoreImage
import CoreImage.CIFilterBuiltins

/// Aides à la prise de vue calculées sur le flux du viseur (GPU).
enum ProOverlays {
    /// Surlignage des zones nettes (focus peaking).
    static func focusPeaking(_ image: CIImage, color: CIColor = CIColor(red: 1, green: 0.15, blue: 0.2)) -> CIImage {
        let extent = image.extent
        let edges = CIFilter.edges()
        edges.inputImage = image
        edges.intensity = 4
        guard let e = edges.outputImage else { return image }
        // Intensité des contours → masque en niveaux de gris (seuil + gain)
        let m = CIFilter.colorMatrix()
        m.inputImage = e
        let gain = CIVector(x: 0.9, y: 0.9, z: 0.9, w: 0)
        m.rVector = gain
        m.gVector = gain
        m.bVector = gain
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.biasVector = CIVector(x: -0.35, y: -0.35, z: -0.35, w: 1)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = m.outputImage
        clamp.minComponents = CIVector(x: 0, y: 0, z: 0, w: 1)
        clamp.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = CIImage(color: color).cropped(to: extent)
        blend.backgroundImage = image
        blend.maskImage = clamp.outputImage?.cropped(to: extent)
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    /// Hachures sur les zones surexposées (zebras).
    static func zebras(_ image: CIImage, threshold: Float = 0.97) -> CIImage {
        let extent = image.extent
        let luma = CIFilter.colorMatrix()
        luma.inputImage = image
        let w = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        luma.rVector = w
        luma.gVector = w
        luma.bVector = w
        luma.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        let srgb = CIFilter.linearToSRGBToneCurve()
        srgb.inputImage = luma.outputImage
        let thresholdFilter = CIFilter.colorThreshold()
        thresholdFilter.inputImage = srgb.outputImage
        thresholdFilter.threshold = threshold
        let stripes = CIFilter.stripesGenerator()
        stripes.center = .zero
        stripes.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 0.85)
        stripes.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
        stripes.width = Float(max(4, min(extent.width, extent.height) / 90))
        stripes.sharpness = 1
        guard let pattern = stripes.outputImage?
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
            .cropped(to: extent),
              let mask = thresholdFilter.outputImage else { return image }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = pattern.composited(over: image)
        blend.backgroundImage = image
        blend.maskImage = mask
        return blend.outputImage?.cropped(to: extent) ?? image
    }

    /// Histogramme RVB (64 classes) calculé sur une version réduite de l'image.
    static func histogram(_ image: CIImage, context: CIContext, bins: Int = 64) -> [SIMD3<Float>]? {
        let scale = min(1, 256 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let srgb = CIFilter.linearToSRGBToneCurve()
        srgb.inputImage = small
        guard let encoded = srgb.outputImage else { return nil }
        let histogram = CIFilter.areaHistogram()
        histogram.inputImage = encoded
        histogram.extent = encoded.extent
        histogram.count = bins
        histogram.scale = 1
        guard let output = histogram.outputImage else { return nil }
        var bitmap = [Float](repeating: 0, count: bins * 4)
        bitmap.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(output, toBitmap: base, rowBytes: bins * 4 * MemoryLayout<Float>.size,
                           bounds: CGRect(x: 0, y: 0, width: bins, height: 1), format: .RGBAf, colorSpace: nil)
        }
        var result = [SIMD3<Float>](repeating: .zero, count: bins)
        var peak: Float = 0.000_001
        for i in 0..<bins {
            let v = SIMD3<Float>(bitmap[i * 4], bitmap[i * 4 + 1], bitmap[i * 4 + 2])
            result[i] = v
            peak = max(peak, v.max())
        }
        // Racine carrée pour lisibilité, normalisée
        return result.map { SIMD3<Float>(($0.x / peak).squareRoot(), ($0.y / peak).squareRoot(), ($0.z / peak).squareRoot()) }
    }
}
