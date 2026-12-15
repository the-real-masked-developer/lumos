import CoreImage
import Metal

/// Contexte Core Image partagé, adossé à Metal (GPU).
enum RenderContext {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    static let commandQueue: MTLCommandQueue? = device?.makeCommandQueue()

    static let shared: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "Lumos",
        ]
        if let queue = commandQueue {
            return CIContext(mtlCommandQueue: queue, options: options)
        }
        return CIContext(options: options)
    }()

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
}

/// Générateur pseudo-aléatoire déterministe (pour que l'aperçu et la photo
/// finale aient les mêmes fuites de lumière).
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}
