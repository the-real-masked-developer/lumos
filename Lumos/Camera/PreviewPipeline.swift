import AVFoundation
import CoreImage

/// Dernière image du viseur, partagée entre la file vidéo et l'affichage Metal.
final class PreviewFrameSource {
    private let lock = NSLock()
    private var image: CIImage?
    private var generation = 0

    func push(_ newImage: CIImage) {
        lock.lock()
        image = newImage
        generation &+= 1
        lock.unlock()
    }

    func latest() -> (image: CIImage?, generation: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (image, generation)
    }
}

/// Transforme chaque image du flux vidéo pour le viseur (rendu pellicule ou aides Pro).
final class PreviewPipeline {
    enum Mode {
        case vintage
        case pro
    }

    struct Config {
        var mode: Mode = .vintage
        var look: FilmLook = .default
        var aspect: AspectRatio = .threeTwo
        var dateStamp = false
        var seed: UInt64 = 7
        var peaking = false
        var zebras = false
        var histogram = true
    }

    let source = PreviewFrameSource()
    /// Histogramme RVB, appelé sur le fil principal.
    var onHistogram: (([SIMD3<Float>]) -> Void)?

    private let lock = NSLock()
    private var _config = Config()
    private var frameIndex = 0
    private let histogramContext = CIContext(options: [.workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue), .cacheIntermediates: false])

    var config: Config {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _config
        }
        set {
            lock.lock()
            _config = newValue
            lock.unlock()
        }
    }

    func process(_ sampleBuffer: CMSampleBuffer, lensKind: Lens.Kind) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let cfg = config
        frameIndex &+= 1
        // Capteur en paysage → viseur en portrait (miroir pour la caméra frontale)
        var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(lensKind == .front ? .leftMirrored : .right)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))

        switch cfg.mode {
        case .vintage:
            var options = FilmRenderer.Options(aspect: cfg.aspect)
            options.dateStamp = cfg.dateStamp
            options.seed = cfg.seed
            options.grainOffset = CGPoint(x: CGFloat(Int.random(in: 0..<512)), y: CGFloat(Int.random(in: 0..<512)))
            image = FilmRenderer.shared.render(image, look: cfg.look, options: options)
        case .pro:
            if cfg.histogram, frameIndex % 6 == 0, let handler = onHistogram,
               let histogram = ProOverlays.histogram(image, context: histogramContext) {
                DispatchQueue.main.async { handler(histogram) }
            }
            if cfg.zebras { image = ProOverlays.zebras(image) }
            if cfg.peaking { image = ProOverlays.focusPeaking(image) }
        }
        source.push(image)
    }
}
