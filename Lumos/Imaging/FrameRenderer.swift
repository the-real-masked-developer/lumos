import ImageIO
import UIKit

/// Ajoute une marge de tirage autour d'une image déjà développée.
enum FrameRenderer {
    struct Caption {
        var filmName: String
        var date: Date
        /// Métadonnées EXIF / TIFF de la prise de vue (pour la fiche technique).
        var metadata: [String: Any]
    }

    static func apply(_ style: FrameStyle, to image: CGImage, caption: Caption) -> CGImage {
        let s = CGFloat(min(image.width, image.height))
        switch style {
        case .none:
            return image
        case .thin:
            let b = s * 0.028
            return paper(image, insets: UIEdgeInsets(top: b, left: b, bottom: b, right: b),
                         color: UIColor(white: 0.985, alpha: 1))
        case .instant:
            return paper(image, insets: UIEdgeInsets(top: s * 0.065, left: s * 0.065, bottom: s * 0.25, right: s * 0.065),
                         color: UIColor(red: 0.972, green: 0.965, blue: 0.948, alpha: 1))
        case .gallery:
            let b = s * 0.13
            return paper(image, insets: UIEdgeInsets(top: b, left: b, bottom: b * 1.12, right: b),
                         color: UIColor(red: 0.968, green: 0.963, blue: 0.952, alpha: 1), bevel: true)
        case .exif:
            return technical(image, caption: caption)
        }
    }

    private static func makeRenderer(size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func paper(_ image: CGImage, insets: UIEdgeInsets, color: UIColor, bevel: Bool = false,
                              decorate: ((UIGraphicsImageRendererContext, CGRect) -> Void)? = nil) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let size = CGSize(width: (w + insets.left + insets.right).rounded(), height: (h + insets.top + insets.bottom).rounded())
        let photoRect = CGRect(x: insets.left.rounded(), y: insets.top.rounded(), width: w, height: h)
        let result = makeRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            if bevel {
                // Biseau blanc du passe-partout
                let inset = min(w, h) * 0.006
                UIColor.white.setFill()
                ctx.fill(photoRect.insetBy(dx: -inset, dy: -inset))
                UIColor(white: 0.84, alpha: 1).setStroke()
                let path = UIBezierPath(rect: photoRect.insetBy(dx: -inset, dy: -inset))
                path.lineWidth = max(1, inset * 0.2)
                path.stroke()
            }
            UIImage(cgImage: image).draw(in: photoRect)
            decorate?(ctx, photoRect)
        }
        return result.cgImage ?? image
    }

    /// Marge blanche et ligne de fiche technique sous la photo :
    /// pellicule et appareil à gauche, focale / ouverture / vitesse / ISO à droite.
    private static func technical(_ image: CGImage, caption: Caption) -> CGImage {
        let s = CGFloat(min(image.width, image.height))
        let side = s * 0.028
        let band = s * 0.11
        let insets = UIEdgeInsets(top: side, left: side, bottom: band, right: side)
        let left = leftCaption(caption)
        let right = settingsLine(from: caption.metadata)
        return paper(image, insets: insets, color: UIColor(white: 0.985, alpha: 1)) { _, photoRect in
            let fontSize = band * 0.2
            let primary: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor(white: 0.12, alpha: 1),
                .kern: fontSize * 0.02,
            ]
            let secondary: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular),
                .foregroundColor: UIColor(white: 0.42, alpha: 1),
                .kern: fontSize * 0.02,
            ]
            let leftString = NSMutableAttributedString(string: left.title, attributes: primary)
            if let device = left.device {
                leftString.append(NSAttributedString(string: "   \(device)", attributes: secondary))
            }
            let rightString = NSAttributedString(string: right, attributes: secondary)
            let baselineY = photoRect.maxY + (band - leftString.size().height) / 2
            leftString.draw(at: CGPoint(x: photoRect.minX, y: baselineY))
            let rightSize = rightString.size()
            rightString.draw(at: CGPoint(x: photoRect.maxX - rightSize.width, y: baselineY))
        }
    }

    private static func leftCaption(_ caption: Caption) -> (title: String, device: String?) {
        let tiff = caption.metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let model = tiff?[kCGImagePropertyTIFFModel as String] as? String
        return (caption.filmName, model)
    }

    /// « 24 mm  ƒ/1,8  1/250 s  ISO 64 » à partir des EXIF.
    static func settingsLine(from metadata: [String: Any]) -> String {
        guard let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] else { return "" }
        var parts: [String] = []
        if let focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber, focal.intValue > 0 {
            parts.append("\(focal.intValue) mm")
        }
        if let aperture = exif[kCGImagePropertyExifFNumber as String] as? NSNumber, aperture.doubleValue > 0 {
            let value = aperture.doubleValue
            let text = value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
            parts.append("ƒ/\(text)")
        }
        if let exposure = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber, exposure.doubleValue > 0 {
            let shutter = ShutterFormatter.string(exposure.doubleValue)
            parts.append(shutter.hasSuffix("\"") ? shutter : "\(shutter) s")
        }
        if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let iso = isos.first {
            parts.append("ISO \(iso.intValue)")
        }
        return parts.joined(separator: "   ")
    }
}
