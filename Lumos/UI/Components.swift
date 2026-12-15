import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.69, blue: 0.29)
    static let panel = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.6)
}

extension FilmLook {
    var swatchColor: Color {
        Color(red: Double(swatch.x), green: Double(swatch.y), blue: Double(swatch.z))
    }
}

/// Sélecteur Vintage / Pro.
struct ModeSwitch: View {
    let mode: CameraModel.Mode
    let onChange: (CameraModel.Mode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment("Vintage", .vintage)
            segment("Pro", .pro)
        }
        .padding(3)
        .background(Capsule().fill(Theme.panel))
    }

    private func segment(_ title: String, _ value: CameraModel.Mode) -> some View {
        Button {
            onChange(value)
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .foregroundStyle(mode == value ? Color.black : Color.white)
                .background(Capsule().fill(mode == value ? Theme.accent : Color.clear))
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: mode)
    }
}

/// Déclencheur. Gère l'appui simple et l'appui maintenu (rafale).
struct ShutterButton: View {
    var tint: Color = .white
    var isBusy = false
    var progress: Double? = nil
    var symbol: String? = nil
    let onTap: () -> Void
    var onPressChanged: ((Bool) -> Void)? = nil

    @State private var pressed = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 4)
                .frame(width: 76, height: 76)
            Circle()
                .fill(tint)
                .frame(width: pressed ? 56 : 64, height: pressed ? 56 : 64)
                .opacity(isBusy ? 0.5 : 1)
            if let progress {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 76, height: 76)
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.7))
            }
        }
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed {
                        pressed = true
                        onPressChanged?(true)
                    }
                }
                .onEnded { _ in
                    pressed = false
                    onPressChanged?(false)
                    onTap()
                }
        )
        .animation(.spring(response: 0.2), value: pressed)
        .sensoryFeedback(.impact(weight: .medium), trigger: pressed) { _, new in new }
        .accessibilityLabel("Déclencheur")
        .accessibilityAddTraits(.isButton)
    }
}

/// Miniature de la dernière photo.
struct ThumbnailButton: View {
    let image: UIImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Bouton rond d'icône.
struct RoundIconButton: View {
    let symbol: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Color.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.panel))
        }
        .buttonStyle(.plain)
    }
}

/// Grille des tiers.
struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3
                    let y = geo.size.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: geo.size.height))
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// Niveau électronique : ligne d'horizon qui passe au vert quand l'appareil est droit.
struct LevelIndicator: View {
    let level: LevelMonitor

    var body: some View {
        let aligned = level.isFlat
            ? hypot(level.flatTilt.x, level.flatTilt.y) < 1.5
            : abs(level.roll) < 0.8
        let color = aligned ? Color.green : Color.white
        ZStack {
            if level.isFlat {
                Circle().stroke(Color.white.opacity(0.5), lineWidth: 1).frame(width: 44, height: 44)
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                    .offset(x: max(-30, min(30, level.flatTilt.x * 2)), y: max(-30, min(30, -level.flatTilt.y * 2)))
            } else {
                HStack(spacing: 0) {
                    Rectangle().fill(color.opacity(0.8)).frame(width: 34, height: 1.5)
                    Spacer().frame(width: 14)
                    Rectangle().fill(color.opacity(0.8)).frame(width: 34, height: 1.5)
                }
                .rotationEffect(.degrees(-level.roll))
                HStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 12, height: 1)
                    Spacer().frame(width: 106)
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 12, height: 1)
                }
            }
        }
        .animation(.linear(duration: 0.08), value: level.roll)
        .allowsHitTesting(false)
    }
}

/// Histogramme RVB.
struct HistogramView: View {
    let values: [SIMD3<Float>]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let channels: [(KeyPath<SIMD3<Float>, Float>, Color)] = [(\.x, .red), (\.y, .green), (\.z, .blue)]
            for (keyPath, color) in channels {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in values.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(values.count - 1)
                    let y = size.height * (1 - CGFloat(min(1, v[keyPath: keyPath])))
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color.opacity(0.45)))
            }
        }
        .frame(width: 110, height: 52)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.45)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
    }
}

/// Carré de mise au point affiché brièvement à l'endroit touché.
struct FocusReticle: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(Theme.accent, lineWidth: 1.5)
            .frame(width: 72, height: 72)
            .allowsHitTesting(false)
    }
}

/// Message temporaire en haut de l'écran.
struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 24)
    }
}

/// Viseur commun : image Metal + mise au point au toucher + zoom au pincement.
struct ViewfinderSurface: View {
    let model: CameraModel
    let aspect: CGFloat // largeur / hauteur

    @State private var reticle: CGPoint?
    @State private var reticleID = 0
    @State private var zoomBase: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            ZStack {
                MetalPreviewView(source: model.pipeline.source)
                if let reticle {
                    FocusReticle()
                        .position(reticle)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let size = geo.size
                guard size.width > 0, size.height > 0 else { return }
                model.focus(atViewfinderPoint: CGPoint(x: location.x / size.width, y: location.y / size.height))
                reticle = location
                reticleID += 1
                let id = reticleID
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if id == reticleID { withAnimation { reticle = nil } }
                }
            }
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        model.setZoom(zoomBase * value.magnification)
                    }
                    .onEnded { value in
                        zoomBase = max(1, min(15, zoomBase * value.magnification))
                    }
            )
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipped()
    }
}
