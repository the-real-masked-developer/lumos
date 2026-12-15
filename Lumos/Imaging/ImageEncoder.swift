import CoreImage
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// Encodage HEIF / JPEG en conservant les métadonnées EXIF d'origine.
enum ImageEncoder {
    enum Format {
        case heif
        case jpeg

        var utType: UTType { self == .heif ? .heic : .jpeg }
    }

    static func encode(_ image: CGImage, metadata: [String: Any]?, format: Format = .heif, quality: CGFloat = 0.92) -> Data? {
        let data = NSMutableData()
        let cfData = data as CFMutableData
        guard let destination = CGImageDestinationCreateWithData(cfData, format.utType.identifier as CFString, 1, nil)
            ?? CGImageDestinationCreateWithData(cfData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        var properties = sanitized(metadata ?? [:], width: image.width, height: image.height)
        properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// L'orientation a déjà été appliquée aux pixels : on la remet à 1 et on met à jour les dimensions.
    private static func sanitized(_ metadata: [String: Any], width: Int, height: Int) -> [String: Any] {
        var m = metadata
        m[kCGImagePropertyOrientation as String] = 1
        m[kCGImagePropertyPixelWidth as String] = width
        m[kCGImagePropertyPixelHeight as String] = height
        if var tiff = m[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            tiff[kCGImagePropertyTIFFSoftware as String] = "Lumos"
            m[kCGImagePropertyTIFFDictionary as String] = tiff
        } else {
            m[kCGImagePropertyTIFFDictionary as String] = [kCGImagePropertyTIFFSoftware as String: "Lumos"]
        }
        if var exif = m[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = width
            exif[kCGImagePropertyExifPixelYDimension as String] = height
            m[kCGImagePropertyExifDictionary as String] = exif
        }
        // Les miniatures / cartes de profondeur d'origine ne correspondent plus à l'image
        m.removeValue(forKey: "{MakerApple}")
        return m
    }

    /// Rendu d'une CIImage vers une CGImage 8 bits sRGB.
    static func cgImage(from image: CIImage, context: CIContext = RenderContext.shared) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: RenderContext.sRGB)
    }

    static func thumbnail(_ image: CGImage, maxSide: CGFloat = 300) -> UIImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let s = min(1, maxSide / max(w, h))
        let size = CGSize(width: max(1, (w * s).rounded()), height: max(1, (h * s).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
