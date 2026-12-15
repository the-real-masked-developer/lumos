import SwiftUI

struct RootView: View {
    @State private var model = CameraModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch model.status {
            case .denied:
                PermissionView()
            case .unavailable:
                MessageView(symbol: "camera.fill", title: "Appareil photo indisponible",
                            message: "Lumos a besoin d'un iPhone équipé d'un appareil photo.")
            default:
                Group {
                    if model.mode == .vintage {
                        VintageCameraView(model: model)
                    } else {
                        ProCameraView(model: model)
                    }
                }
                .transition(.opacity)
            }

            // Effet d'obturateur
            ShutterBlink(trigger: model.shutterTick)

            if let toast = model.toast {
                VStack {
                    ToastView(text: toast)
                        .padding(.top, 70)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.toast)
        .animation(.easeInOut(duration: 0.2), value: model.mode)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { model.start() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if model.status == .running || model.status == .idle { model.start() }
            case .background:
                model.stop()
            default:
                break
            }
        }
        .sheet(item: $model.review) { photo in
            ReviewView(model: model, photo: photo)
        }
    }
}

/// Bref voile noir au déclenchement.
struct ShutterBlink: View {
    let trigger: Int
    @State private var visible = false

    var body: some View {
        Color.black
            .opacity(visible ? 0.85 : 0)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .onChange(of: trigger) { _, _ in
                visible = true
                withAnimation(.easeOut(duration: 0.25)) { visible = false }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: trigger)
    }
}

struct PermissionView: View {
    var body: some View {
        MessageView(symbol: "camera.aperture", title: "Accès à l'appareil photo",
                    message: "Lumos a besoin de l'appareil photo pour fonctionner. Autorisez-le dans les Réglages.",
                    actionTitle: "Ouvrir les Réglages") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }
}

struct MessageView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.system(size: 22, weight: .semibold, design: .serif))
            Text(message)
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(.black)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}
