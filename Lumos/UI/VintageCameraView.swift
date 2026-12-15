import PhotosUI
import SwiftUI

/// Mode Vintage : on choisit une pellicule, on déclenche, la photo est développée et enregistrée.
struct VintageCameraView: View {
    @Bindable var model: CameraModel
    @State private var pickerItem: PhotosPickerItem?

    private var viewfinderAspect: CGFloat {
        1 / model.aspect.longOverShort // portrait : largeur / hauteur
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)

            Spacer(minLength: 0)
            ViewfinderSurface(model: model, aspect: viewfinderAspect)
                .padding(.horizontal, model.aspect == .square || model.aspect == .fiveFour ? 12 : 0)
                .animation(.snappy, value: model.aspect)
            Spacer(minLength: 0)

            lookHeader
                .padding(.top, 12)
            FilmCarousel(selected: model.look) { model.selectLook($0) }
                .padding(.vertical, 12)
            bottomBar
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            ModeSwitch(mode: model.mode) { model.setMode($0) }
            Spacer()
            if model.capabilities.hasFlash {
                RoundIconButton(symbol: model.flashOn ? "bolt.fill" : "bolt.slash", active: model.flashOn) {
                    model.flashOn.toggle()
                }
            }
            RoundIconButton(symbol: "calendar", active: model.dateStamp) {
                model.setDateStamp(!model.dateStamp)
            }
            Menu {
                Picker("Format", selection: Binding(get: { model.aspect }, set: { model.setAspect($0) })) {
                    ForEach(AspectRatio.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Text(model.aspect.title)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(minWidth: 40, minHeight: 40)
                    .background(Circle().fill(Theme.panel))
            }
            Menu {
                Picker("Cadre", selection: Binding(get: { model.frameStyle }, set: {
                    model.frameStyle = $0
                    model.saveSettings()
                })) {
                    ForEach(FrameStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(style)
                    }
                }
                Toggle("Garder aussi sans cadre", isOn: Binding(get: { model.keepUnframedCopy }, set: {
                    model.keepUnframedCopy = $0
                    model.saveSettings()
                }))
            } label: {
                Image(systemName: model.frameStyle.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(model.frameStyle == .none ? Color.white : Theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.panel))
            }
        }
    }

    private var lookHeader: some View {
        VStack(spacing: 4) {
            Text(model.look.name)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .foregroundStyle(.white)
            Text("\(model.look.camera) · ISO \(model.look.iso) · \(model.frameStyle.title)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
        }
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: 0.2), value: model.look.id)
    }

    private var bottomBar: some View {
        HStack {
            ThumbnailButton(image: model.lastThumbnail) {
                if let photo = model.lastDeveloped { model.review = photo }
            }
            Spacer()
            ShutterButton(tint: model.look.swatchColor, isBusy: model.isCapturing) {
                model.shutterPressed()
            }
            Spacer()
            VStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 17))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Theme.panel))
                }
                RoundIconButton(symbol: "arrow.triangle.2.circlepath.camera") {
                    model.toggleFrontCamera()
                }
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run { model.developImported(data) }
                }
                await MainActor.run { pickerItem = nil }
            }
        }
    }
}

/// Carrousel des pellicules.
struct FilmCarousel: View {
    let selected: FilmLook
    let onSelect: (FilmLook) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(FilmLook.catalog) { look in
                        Button {
                            onSelect(look)
                            withAnimation { proxy.scrollTo(look.id, anchor: .center) }
                        } label: {
                            FilmCanister(look: look, isSelected: look == selected)
                        }
                        .buttonStyle(.plain)
                        .id(look.id)
                    }
                }
                .padding(.horizontal, 20)
            }
            .onAppear { proxy.scrollTo(selected.id, anchor: .center) }
        }
        .sensoryFeedback(.selection, trigger: selected.id)
    }
}

/// Petite « cartouche » de pellicule.
struct FilmCanister: View {
    let look: FilmLook
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [look.swatchColor, look.swatchColor.opacity(0.55)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 50, height: 62)
                VStack(spacing: 1) {
                    Text("\(look.iso)")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                    Text("ISO")
                        .font(.system(size: 7, weight: .bold))
                }
                .foregroundStyle(.black.opacity(0.75))
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                    .frame(width: 56, height: 68)
            }
            .frame(width: 58, height: 70)
            Text(look.name)
                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .lineLimit(1)
                .frame(width: 70)
        }
        .scaleEffect(isSelected ? 1.06 : 1)
        .animation(.snappy, value: isSelected)
    }
}
