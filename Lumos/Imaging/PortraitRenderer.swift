import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Flou d'arrière-plan « portrait » à partir d'un masque de sujet calculé par Vision.
///
/// L'ouverture des iPhone étant fixe, le flou est synthétique : Vision détoure le
/// sujet principal (personne, animal ou objet), puis un flou à rayon variable
/// est appliqué à l'arrière-plan, avec une transition douce.
enum PortraitRenderer {
    static func subjectMask(for image: CIImage) -> CIImage? {
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([foreground])
            if let observation = foreground.results?.first {
                let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
                return CIImage(cvPixelBuffer: buffer)
            }
        } catch {
            // on tente la segmentation de personnes ci-dessous
        }
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .accurate
        do {
            try handler.perform([person])
            if let buffer = person.results?.first?.pixelBuffer {
                let mask = CIImage(cvPixelBuffer: buffer)
                let sx = image.extent.width / mask.extent.width
                let sy = image.extent.height / mask.extent.height
                return mask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            }
        } catch {
            return nil
        }
        return nil
    }

    /// - Parameter strength: 0…1, intensité du flou.
    static func apply(to input: CIImage, strength: Float) -> CIImage? {
        let image = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
        guard let subject = subjectMask(for: image) else { return nil }
        let extent = image.extent
        let shortSide = min(extent.width, extent.height)

        // Masque d'arrière-plan = 1 − sujet, adouci pour éviter les détourages durs
        let invert = CIFilter.colorMatrix()
        invert.inputImage = subject
        let r = CIVector(x: -1, y: 0, z: 0, w: 0)
        invert.rVector = r
        invert.gVector = r
        invert.bVector = r
        invert.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        invert.biasVector = CIVector(x: 1, y: 1, z: 1, w: 1)
        guard let background = invert.outputImage?
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(shortSide * 0.006))
            .cropped(to: extent) else { return nil }

        let blur = CIFilter.maskedVariableBlur()
        blur.inputImage = image.clampedToExtent()
        blur.mask = background
        blur.radius = Float(shortSide) * 0.022 * max(0.1, strength)
        return blur.outputImage?.cropped(to: extent)
    }
}
