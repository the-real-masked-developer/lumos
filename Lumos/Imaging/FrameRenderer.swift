import UIKit

/// Ajoute un cadre « tirage » autour d'une image déjà développée.
enum FrameRenderer {
    struct Caption {
        var filmName: String
        var iso: Int
        var date: Date
    }

    static func apply(_ style: FrameStyle, to image: CGImage, caption: Caption) -> CGImage {
        switch style {
        case .none:
            return image
        case .thin:
            let b = CGFloat(min(image.width, image.height)) * 0.028
            return paper(image, insets: UIEdgeInsets(top: b, left: b, bottom: b, right: b),
                         color: UIColor(white: 0.985, alpha: 1), caption: nil)
        case .instant:
            let s = CGFloat(min(image.width, image.height))
            return paper(image, insets: UIEdgeInsets(top: s * 0.065, left: s * 0.065, bottom: s * 0.27, right: s * 0.065),
                         color: UIColor(red: 0.972, green: 0.962, blue: 0.94, alpha: 1), caption: caption)
        case .gallery:
            let b = CGFloat(min(image.width, image.height)) * 0.13
            return paper(image, insets: UIEdgeInsets(top: b, left: b, bottom: b * 1.15, right: b),
                         color: UIColor(red: 0.965, green: 0.958, blue: 0.945, alpha: 1), caption: nil, bevel: true)
        case .filmStrip:
            return filmStrip(image, caption: caption)
        }
    }

    private static func makeRenderer(size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func paper(_ image: CGImage, insets: UIEdgeInsets, color: UIColor, caption: Caption?, bevel: Bool = false) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let size = CGSize(width: (w + insets.left + insets.right).rounded(), height: (h + insets.top + insets.bottom).rounded())
        let photoRect = CGRect(x: insets.left.rounded(), y: insets.top.rounded(), width: w, height: h)
        let result = makeRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            if bevel {
                // Biseau du passe-partout
                let inset = min(w, h) * 0.006
                UIColor(white: 1, alpha: 1).setFill()
                ctx.fill(photoRect.insetBy(dx: -inset, dy: -inset))
                UIColor(white: 0.82, alpha: 1).setStroke()
                let path = UIBezierPath(rect: photoRect.insetBy(dx: -inset, dy: -inset))
                path.lineWidth = max(1, inset * 0.25)
                path.stroke()
            }
            UIImage(cgImage: image).draw(in: photoRect)
            // Léger liseré d'ombre autour de la photo, comme sur un vrai tirage
            UIColor(white: 0, alpha: 0.08).setStroke()
            let edge = UIBezierPath(rect: photoRect)
            edge.lineWidth = max(1, min(w, h) * 0.0015)
            edge.stroke()

            if let caption {
                let text = captionText(caption)
                let fontSize = insets.bottom * 0.16
                let font = UIFont(name: "Noteworthy-Bold", size: fontSize) ?? UIFont.italicSystemFont(ofSize: fontSize)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: UIColor(red: 0.18, green: 0.2, blue: 0.32, alpha: 0.78),
                ]
                let str = NSAttributedString(string: text, attributes: attributes)
                let bounds = str.size()
                let origin = CGPoint(x: photoRect.maxX - bounds.width - insets.right * 0.3,
                                     y: photoRect.maxY + (insets.bottom - bounds.height) / 2)
                str.draw(at: origin)
            }
        }
        return result.cgImage ?? image
    }

    private static func captionText(_ caption: Caption) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: caption.date)
    }

    /// Bande de film 35 mm : perforations, numéros d'image et marquages de bord.
    private static func filmStrip(_ image: CGImage, caption: Caption) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let portrait = h > w
        // Dimensions dans le repère « film » : la longueur court le long de la pellicule.
        let frameLong = portrait ? h : w
        let frameShort = portrait ? w : h
        let mm = frameShort / 24 // l'image fait 24 mm de haut sur une pellicule 35 mm
        let band = 5.5 * mm
        let gap = 1.5 * mm
        let stripLong = frameLong + 2 * gap
        let stripShort = frameShort + 2 * band
        let size = portrait ? CGSize(width: stripShort, height: stripLong) : CGSize(width: stripLong, height: stripShort)

        let result = makeRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.05, green: 0.045, blue: 0.04, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            let photoRect = portrait
                ? CGRect(x: band, y: gap, width: w, height: h)
                : CGRect(x: gap, y: band, width: w, height: h)
            UIImage(cgImage: image).draw(in: photoRect)

            // Repère film : x le long de la bande, y en travers.
            cg.saveGState()
            if portrait {
                cg.translateBy(x: size.width, y: 0)
                cg.rotate(by: .pi / 2)
            }
            // Perforations (pas de 4,75 mm, 2,8 × 2 mm)
            let holeW = 1.98 * mm, holeH = 2.79 * mm
            let pitch = 4.75 * mm
            let edgeOffset = (band - holeH) / 2 - 0.4 * mm
            let holeColor = UIColor(red: 0.85, green: 0.83, blue: 0.78, alpha: 1)
            holeColor.setFill()
            var x = (stripLong.truncatingRemainder(dividingBy: pitch)) / 2 + (pitch - holeW) / 2
            while x + holeW <= stripLong {
                for y in [edgeOffset, stripShort - edgeOffset - holeH] {
                    UIBezierPath(roundedRect: CGRect(x: x, y: y, width: holeW, height: holeH), cornerRadius: 0.45 * mm).fill()
                }
                x += pitch
            }
            // Marquages de bord (texte orangé, comme l'impression latente)
            let markFont = UIFont.monospacedSystemFont(ofSize: 1.3 * mm, weight: .bold)
            let markColor = UIColor(red: 1.0, green: 0.62, blue: 0.2, alpha: 0.85)
            let attrs: [NSAttributedString.Key: Any] = [.font: markFont, .foregroundColor: markColor]
            let frameNumber = Int.random(in: 1...36)
            let top = NSAttributedString(string: "LUMOS \(caption.iso)   \(caption.filmName.uppercased())", attributes: attrs)
            let bottomLeft = NSAttributedString(string: "\(frameNumber)", attributes: attrs)
            let bottomRight = NSAttributedString(string: "\(frameNumber)A  ▸", attributes: attrs)
            let lineY = edgeOffset + holeH + 0.1 * mm
            top.draw(at: CGPoint(x: gap + 6 * mm, y: lineY))
            let bottomY = stripShort - band + 0.1 * mm
            bottomLeft.draw(at: CGPoint(x: gap + 3 * mm, y: bottomY))
            bottomRight.draw(at: CGPoint(x: stripLong * 0.55, y: bottomY))
            cg.restoreGState()
        }
        return result.cgImage ?? image
    }
}
