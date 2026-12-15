import AVFoundation
import SwiftUI

enum ProControl: String, CaseIterable, Identifiable {
    case iso, shutter, ev, focus, wb, zoom
    var id: String { rawValue }
}

/// Mode Pro : contrôle total de l'appareil, RAW / ProRAW, scènes spécialisées.
struct ProCameraView: View {
    @Bindable var model: CameraModel
    @State private var activeControl: ProControl?

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 8)

            ViewfinderSurface(model: model, aspect: 3.0 / 4.0)
                .overlay { if model.showGrid { GridOverlay() } }
                .overlay { if model.showLevel { LevelIndicator(level: model.level) } }
                .overlay(alignment: .topLeading) {
                    if model.showHistogram && !model.histogram.isEmpty {
                        HistogramView(values: model.histogram).padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) { badge.padding(8) }
                .overlay(alignment: .bottom) { viewfinderBottom }
                .overlay { captureOverlay }

            ReadoutBar(model: model, active: $activeControl)
                .padding(.top, 6)

            bottomBar
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
        }
    }

    // MARK: Barre du haut

    private var topBar: some View {
        HStack(spacing: 10) {
            ModeSwitch(mode: model.mode) { model.setMode($0) }
            Spacer()
            formatMenu
            if model.capabilities.hasFlash {
                Menu {
                    Picker("Flash", selection: $model.proFlash) {
                        Label("Désactivé", systemImage: "bolt.slash").tag(AVCaptureDevice.FlashMode.off)
                        Label("Auto", systemImage: "bolt.badge.a").tag(AVCaptureDevice.FlashMode.auto)
                        Label("Activé", systemImage: "bolt.fill").tag(AVCaptureDevice.FlashMode.on)
                    }
                } label: {
                    Image(systemName: model.proFlash == .off ? "bolt.slash" : "bolt.fill")
                        .foregroundStyle(model.proFlash == .off ? Color.white : Theme.accent)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Theme.panel))
                }
            }
            overlaysMenu
        }
    }

    private var formatMenu: some View {
        Menu {
            Picker("Format", selection: Binding(get: { model.format }, set: {
                model.format = $0
                model.settingsChanged()
            })) {
                ForEach(PhotoFormat.allCases) { Text($0.title).tag($0) }
            }
            if model.capabilities.supportsProRAW {
                Toggle("Apple ProRAW", isOn: Binding(get: { model.preferProRAW }, set: {
                    model.preferProRAW = $0
                    model.settingsChanged()
                }))
            }
            if model.capabilities.megapixelOptions.count > 1 {
                Picker("Définition", selection: Binding(get: { model.megapixels }, set: {
                    model.megapixels = $0
                    model.settingsChanged()
                })) {
                    ForEach(model.capabilities.megapixelOptions, id: \.self) { Text("\($0) Mpx").tag($0) }
                }
            }
            if model.scene == .portrait {
                Picker("Flou d'arrière-plan", selection: $model.portraitBlur) {
                    Text("Léger").tag(Float(0.35))
                    Text("Moyen").tag(Float(0.6))
                    Text("Fort").tag(Float(0.95))
                }
            }
        } label: {
            Text(formatLabel)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(model.format.isRAW ? Theme.accent : Color.white)
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(Capsule().fill(Theme.panel))
        }
    }

    private var formatLabel: String {
        switch model.format {
        case .heif: return "HEIF \(model.megapixels)M"
        case .raw, .rawPlusHEIF:
            let raw = model.preferProRAW && model.capabilities.supportsProRAW ? "ProRAW" : "RAW"
            return model.format == .raw ? raw : "\(raw)+H"
        }
    }

    private var overlaysMenu: some View {
        Menu {
            Toggle("Grille", isOn: Binding(get: { model.showGrid }, set: { model.showGrid = $0; model.settingsChanged() }))
            Toggle("Niveau", isOn: Binding(get: { model.showLevel }, set: { model.showLevel = $0; model.settingsChanged() }))
            Toggle("Histogramme", isOn: Binding(get: { model.showHistogram }, set: { model.showHistogram = $0; model.settingsChanged() }))
            Toggle("Surlignage de netteté", isOn: Binding(get: { model.peaking }, set: { model.peaking = $0; model.settingsChanged() }))
            Toggle("Zébras (hautes lumières)", isOn: Binding(get: { model.zebras }, set: { model.zebras = $0; model.settingsChanged() }))
        } label: {
            Image(systemName: "viewfinder")
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.panel))
        }
    }

    // MARK: Viseur

    private var badge: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if model.longExposureFormat {
                Text("POSE LONGUE")
            }
            if model.drive != .single {
                Text(driveSummary)
            }
            if model.timerSeconds > 0 {
                Label("\(model.timerSeconds) s", systemImage: "timer")
            }
        }
        .font(.system(size: 10, weight: .bold, design: .monospaced))
        .foregroundStyle(Theme.accent)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(model.drive == .single && model.timerSeconds == 0 && !model.longExposureFormat ? 0 : 0.45)))
    }

    private var driveSummary: String {
        switch model.drive {
        case .single: return ""
        case .burst: return "RAFALE"
        case .bracket: return "AEB ±\(Int(model.bracketStep))"
        case .stack: return "EMPILEMENT ×\(model.stackFrames)\(model.stackLighten ? " MAX" : "")"
        }
    }

    private var viewfinderBottom: some View {
        VStack(spacing: 8) {
            if let control = activeControl {
                ControlPanel(model: model, control: control)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                lensSelector
                sceneStrip
            }
        }
        .padding(.bottom, 8)
        .animation(.snappy, value: activeControl)
    }

    private var lensSelector: some View {
        HStack(spacing: 6) {
            ForEach(model.backLenses) { lens in
                Button {
                    model.select(lens: lens)
                } label: {
                    Text(lens.label)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(model.activeLens == lens ? Theme.accent : Color.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.black.opacity(0.5)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.25)))
    }

    private var sceneStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ProScene.allCases) { scene in
                    Button {
                        model.applyScene(scene)
                    } label: {
                        Label(scene.title, systemImage: scene.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.scene == scene ? Color.black : Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(model.scene == scene ? Theme.accent : Color.black.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private var captureOverlay: some View {
        if let countdown = model.countdown {
            Text("\(countdown)")
                .font(.system(size: 96, weight: .thin, design: .rounded))
                .foregroundStyle(.white)
                .shadow(radius: 10)
                .contentTransition(.numericText())
        } else if let done = model.stackProgress {
            VStack(spacing: 10) {
                Text("Empilement \(done) / \(model.stackFrames)")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                ProgressView(value: Double(done), total: Double(max(model.stackFrames, 1)))
                    .tint(Theme.accent)
                    .frame(width: 180)
                Text(model.stackAlign ? "Restez immobile" : "Ne touchez pas l'iPhone")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                Button("Arrêter et enregistrer") { model.cancelCapture() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial))
        }
    }

    // MARK: Barre du bas

    private var bottomBar: some View {
        HStack {
            ThumbnailButton(image: model.lastThumbnail) {}
            Spacer()
            ShutterButton(tint: .white,
                          isBusy: model.isCapturing && model.drive != .burst,
                          progress: model.stackProgress.map { Double($0) / Double(max(model.stackFrames, 1)) },
                          symbol: model.drive == .single ? nil : model.drive.symbol,
                          onTap: { model.shutterPressed() },
                          onPressChanged: { pressed in
                              if pressed { model.shutterDown() } else { model.shutterUp() }
                          })
            Spacer()
            driveMenu
        }
    }

    private var driveMenu: some View {
        Menu {
            Picker("Mode", selection: $model.drive) {
                ForEach(DriveMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            if model.drive == .stack {
                Picker("Nombre de poses", selection: $model.stackFrames) {
                    ForEach([4, 8, 12, 16, 20, 30, 45, 60], id: \.self) { Text("\($0) poses").tag($0) }
                }
                Toggle("Traînées (éclaircir)", isOn: $model.stackLighten)
                Toggle("Aligner (main levée)", isOn: $model.stackAlign)
            }
            if model.drive == .bracket {
                Picker("Écart", selection: $model.bracketStep) {
                    Text("±1 IL").tag(Float(1))
                    Text("±2 IL").tag(Float(2))
                    Text("±3 IL").tag(Float(3))
                }
            }
            Picker("Retardateur", selection: $model.timerSeconds) {
                Text("Sans retardateur").tag(0)
                Text("2 s").tag(2)
                Text("3 s").tag(3)
                Text("10 s").tag(10)
            }
        } label: {
            Image(systemName: model.drive.symbol)
                .font(.system(size: 17))
                .foregroundStyle(model.drive == .single ? Color.white : Theme.accent)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Theme.panel))
        }
    }
}

/// Valeurs d'exposition ; touchez-en une pour la régler.
struct ReadoutBar: View {
    @Bindable var model: CameraModel
    @Binding var active: ProControl?

    var body: some View {
        HStack(spacing: 0) {
            cell(.iso, "ISO", isoText, auto: model.controls.isoAuto)
            cell(.shutter, "S", ShutterFormatter.string(model.controls.shutterAuto ? model.readout.shutter : model.controls.shutter),
                 auto: model.controls.shutterAuto)
            cell(.ev, model.controls.isoAuto || model.controls.shutterAuto ? "EV" : "MESURE", evText, auto: false)
            cell(.focus, "MAP", focusText, auto: model.controls.focusAuto)
            cell(.wb, "BdB", "\(Int(model.controls.whiteBalanceAuto ? model.readout.temperature : model.controls.temperature))K",
                 auto: model.controls.whiteBalanceAuto)
            cell(.zoom, "ZOOM", String(format: "%.1f×", model.readout.zoom * (model.activeLens?.zoom ?? 1)), auto: false)
        }
        .padding(.horizontal, 8)
    }

    private var isoText: String {
        "\(Int((model.controls.isoAuto ? model.readout.iso : model.controls.iso).rounded()))"
    }

    private var evText: String {
        let manual = !(model.controls.isoAuto || model.controls.shutterAuto)
        let value = manual ? model.readout.meterOffset : model.controls.bias
        return String(format: "%+.1f", value)
    }

    private var focusText: String {
        let p = model.controls.focusAuto ? model.readout.lensPosition : model.controls.lensPosition
        if p >= 0.99 { return "∞" }
        return String(format: "%.2f", p)
    }

    private func cell(_ control: ProControl, _ title: String, _ value: String, auto: Bool) -> some View {
        Button {
            active = active == control ? nil : control
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Text(title)
                    if auto { Text("A").foregroundStyle(Theme.accent) }
                }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.secondaryText)
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active == control ? Theme.accent : (auto ? Color.white : Theme.accent.opacity(0.9)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(active == control ? Theme.panel : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

/// Panneau de réglage d'un paramètre (curseur + automatique + préréglages).
struct ControlPanel: View {
    @Bindable var model: CameraModel
    let control: ProControl

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                presets
                if let autoBinding {
                    Button {
                        autoBinding.wrappedValue.toggle()
                    } label: {
                        Text("AUTO")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(autoBinding.wrappedValue ? Color.black : Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(autoBinding.wrappedValue ? Theme.accent : Color.white.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
            slider
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial))
        .padding(.horizontal, 10)
    }

    private var caps: DeviceCapabilities { model.capabilities }

    private var title: String {
        switch control {
        case .iso: return "Sensibilité ISO"
        case .shutter: return "Vitesse d'obturation"
        case .ev: return "Correction d'exposition"
        case .focus: return caps.minimumFocusDistance > 0 ? "Mise au point (min. \(caps.minimumFocusDistance / 10) cm)" : "Mise au point"
        case .wb: return "Balance des blancs"
        case .zoom: return "Zoom numérique"
        }
    }

    private var autoBinding: Binding<Bool>? {
        switch control {
        case .iso:
            return Binding(get: { model.controls.isoAuto }, set: { v in model.updateControls { $0.isoAuto = v } })
        case .shutter:
            return Binding(get: { model.controls.shutterAuto }, set: { v in model.updateControls { $0.shutterAuto = v } })
        case .focus:
            return Binding(get: { model.controls.focusAuto }, set: { v in model.updateControls { $0.focusAuto = v } })
        case .wb:
            return Binding(get: { model.controls.whiteBalanceAuto }, set: { v in model.updateControls { $0.whiteBalanceAuto = v } })
        case .ev, .zoom:
            return nil
        }
    }

    @ViewBuilder
    private var presets: some View {
        switch control {
        case .wb:
            HStack(spacing: 4) {
                presetButton("lightbulb", 3200)
                presetButton("light.panel", 4000)
                presetButton("sun.max", 5500)
                presetButton("cloud", 6500)
                presetButton("building.2", 7500)
            }
        case .focus:
            Button("∞") {
                model.updateControls {
                    $0.focusAuto = false
                    $0.lensPosition = 1
                }
            }
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Theme.accent)
        case .ev:
            Button("0") { model.updateControls { $0.bias = 0 } }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.accent)
        default:
            EmptyView()
        }
    }

    private func presetButton(_ symbol: String, _ kelvin: Float) -> some View {
        Button {
            model.updateControls {
                $0.whiteBalanceAuto = false
                $0.temperature = kelvin
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var slider: some View {
        switch control {
        case .iso:
            let lo = log2(Double(caps.minISO)), hi = log2(Double(max(caps.maxISO, caps.minISO + 1)))
            Slider(value: Binding(get: {
                min(max(log2(Double(model.controls.isoAuto ? model.readout.iso : model.controls.iso)), lo), hi)
            }, set: { v in
                model.updateControls {
                    $0.isoAuto = false
                    $0.iso = Float(pow(2, v))
                }
            }), in: lo...hi)
            .tint(Theme.accent)
        case .shutter:
            let lo = log2(caps.minShutter), hi = log2(max(caps.maxShutter, caps.minShutter * 2))
            Slider(value: Binding(get: {
                min(max(log2(model.controls.shutterAuto ? max(model.readout.shutter, caps.minShutter) : model.controls.shutter), lo), hi)
            }, set: { v in
                model.updateControls {
                    $0.shutterAuto = false
                    $0.shutter = pow(2, v)
                }
            }), in: lo...hi)
            .tint(Theme.accent)
        case .ev:
            let lo = Double(max(caps.minBias, -4)), hi = Double(min(caps.maxBias, 4))
            Slider(value: Binding(get: { Double(model.controls.bias) }, set: { v in
                model.updateControls { $0.bias = Float((v * 10).rounded() / 10) }
            }), in: lo...hi)
            .tint(Theme.accent)
        case .focus:
            HStack {
                Image(systemName: "camera.macro").foregroundStyle(Theme.secondaryText)
                Slider(value: Binding(get: {
                    Double(model.controls.focusAuto ? model.readout.lensPosition : model.controls.lensPosition)
                }, set: { v in
                    model.updateControls {
                        $0.focusAuto = false
                        $0.lensPosition = Float(v)
                    }
                }), in: 0...1)
                .tint(Theme.accent)
                Image(systemName: "mountain.2").foregroundStyle(Theme.secondaryText)
            }
        case .wb:
            Slider(value: Binding(get: {
                Double(model.controls.whiteBalanceAuto ? model.readout.temperature : model.controls.temperature)
            }, set: { v in
                model.updateControls {
                    $0.whiteBalanceAuto = false
                    $0.temperature = Float(v.rounded())
                }
            }), in: 2500...10000)
            .tint(LinearGradient(colors: [.orange, .white, .blue], startPoint: .leading, endPoint: .trailing))
        case .zoom:
            let lo = log2(Double(max(caps.minZoom, 1))), hi = log2(Double(max(caps.maxZoom, 1.5)))
            Slider(value: Binding(get: { min(max(log2(Double(model.readout.zoom)), lo), hi) }, set: { v in
                model.setZoom(CGFloat(pow(2, v)))
            }), in: lo...hi)
            .tint(Theme.accent)
        }
    }
}
