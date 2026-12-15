import AVFoundation
import CoreImage
import ImageIO
import Observation
import SwiftUI
import UIKit

/// Photo vintage développée, conservée pour pouvoir changer de cadre après coup.
struct DevelopedPhoto: Identifiable {
    let id = UUID()
    let image: CGImage
    let metadata: [String: Any]
    let look: FilmLook
    let date: Date
}

/// État central de l'app : relie l'interface, l'appareil photo et l'enregistrement.
@Observable
final class CameraModel {
    enum Mode: String {
        case vintage
        case pro
    }

    enum Status {
        case idle
        case running
        case denied
        case unavailable
    }

    // MARK: État général

    var mode: Mode = .vintage
    var status: Status = .idle
    var lenses: [Lens] = []
    var activeLens: Lens?
    var capabilities = DeviceCapabilities()
    var readout = ExposureReadout()
    var histogram: [SIMD3<Float>] = []
    var toast: String?
    var lastThumbnail: UIImage?
    var shutterTick = 0
    var isCapturing = false
    var stackProgress: Int?
    var countdown: Int?
    var review: DevelopedPhoto?
    var lastDeveloped: DevelopedPhoto?

    // MARK: Vintage

    var look: FilmLook = .default
    var aspect: AspectRatio = .threeTwo
    var frameStyle: FrameStyle = .none
    var keepUnframedCopy = false
    var dateStamp = false
    var flashOn = false
    var useFrontCamera = false

    // MARK: Pro

    var scene: ProScene = .manual
    var controls = ManualControls()
    var format: PhotoFormat = .raw
    var preferProRAW = true
    var megapixels = 12
    var drive: DriveMode = .single {
        didSet { if oldValue != drive { updateProRAW() } }
    }
    var stackFrames = 16
    var stackLighten = false
    var stackAlign = false
    var bracketStep: Float = 2
    var timerSeconds = 0
    var portraitBlur: Float = 0.6
    var proFlash: AVCaptureDevice.FlashMode = .off
    var showGrid = true
    var showLevel = true
    var showHistogram = true
    var peaking = false
    var zebras = false
    var longExposureFormat = false

    // MARK: Services

    @ObservationIgnored let controller = CameraController()
    @ObservationIgnored let pipeline = PreviewPipeline()
    let level = LevelMonitor()
    @ObservationIgnored private var readoutTimer: Timer?
    @ObservationIgnored private let developQueue = DispatchQueue(label: "lumos.develop", qos: .userInitiated)
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        restoreSettings()
        FilmRenderer.shared.warmUp(FilmLook.catalog)
        pipeline.onHistogram = { [weak self] values in self?.histogram = values }
        let pipeline = self.pipeline
        controller.frameHandler = { buffer, kind in
            pipeline.process(buffer, lensKind: kind)
        }
        updatePreviewConfig()
    }

    // MARK: - Cycle de vie

    func start() {
        Task { @MainActor in
            guard await CameraController.requestAccess() else {
                self.status = .denied
                return
            }
            if self.lenses.isEmpty {
                self.lenses = CameraController.availableLenses()
            }
            guard let lens = self.activeLens ?? self.initialLens() else {
                self.status = .unavailable
                return
            }
            self.activeLens = lens
            self.controller.start(with: lens) { [weak self] caps in
                guard let self else { return }
                self.capabilities = caps
                self.status = .running
                self.applyModeSettings()
            }
            self.level.start()
            self.startReadoutTimer()
        }
    }

    func stop() {
        controller.stop()
        level.stop()
        readoutTimer?.invalidate()
        readoutTimer = nil
    }

    private func initialLens() -> Lens? {
        if mode == .vintage && useFrontCamera, let front = lenses.first(where: { $0.isFront }) { return front }
        return lenses.first { $0.kind == .wide } ?? lenses.first { !$0.isFront } ?? lenses.first
    }

    var backLenses: [Lens] { lenses.filter { !$0.isFront } }

    private func startReadoutTimer() {
        readoutTimer?.invalidate()
        readoutTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self, self.mode == .pro, let r = self.controller.readout() else { return }
            if r != self.readout { self.readout = r }
        }
    }

    // MARK: - Modes

    func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        saveSettings()
        if newMode == .pro, activeLens?.isFront == true, let wide = lenses.first(where: { $0.kind == .wide }) {
            select(lens: wide)
        } else if newMode == .vintage, useFrontCamera, let front = lenses.first(where: { $0.isFront }) {
            select(lens: front)
        }
        applyModeSettings()
    }

    /// Applique les réglages propres au mode courant à l'appareil.
    private func applyModeSettings() {
        updatePreviewConfig()
        switch mode {
        case .vintage:
            controller.apply(ManualControls())
            if longExposureFormat { setLongExposure(false) }
            controller.setZoom(1)
        case .pro:
            controller.apply(controls)
            updateProRAW()
        }
    }

    func updatePreviewConfig() {
        var config = pipeline.config
        config.mode = mode == .vintage ? .vintage : .pro
        config.look = look
        config.aspect = aspect
        config.dateStamp = dateStamp
        config.peaking = peaking
        config.zebras = zebras
        config.histogram = showHistogram
        pipeline.config = config
    }

    // MARK: - Objectifs

    func select(lens: Lens, then completion: ((DeviceCapabilities) -> Void)? = nil) {
        activeLens = lens
        controller.selectLens(lens) { [weak self] caps in
            guard let self else { return }
            self.capabilities = caps
            if self.mode == .pro { self.updateProRAW() }
            completion?(caps)
        }
    }

    func toggleFrontCamera() {
        useFrontCamera.toggle()
        saveSettings()
        let target = useFrontCamera ? lenses.first(where: { $0.isFront }) : lenses.first(where: { $0.kind == .wide })
        if let target { select(lens: target) }
    }

    func setZoom(_ factor: CGFloat) {
        controller.setZoom(factor)
    }

    /// Point touché dans le viseur (0…1, repère portrait) → mise au point et mesure.
    func focus(atViewfinderPoint p: CGPoint) {
        // Le viseur vintage est recadré : on ramène le point dans l'image capteur complète (3:4).
        var point = p
        if mode == .vintage {
            let full = CGRect(x: 0, y: 0, width: 3000, height: 4000)
            let crop = aspect.crop(full)
            point = CGPoint(x: (crop.minX + p.x * crop.width) / full.width, y: (crop.minY + p.y * crop.height) / full.height)
        }
        let devicePoint = activeLens?.isFront == true
            ? CGPoint(x: point.y, y: point.x)
            : CGPoint(x: point.y, y: 1 - point.x)
        controller.focus(at: devicePoint, focusLocked: !controls.focusAuto && mode == .pro)
    }

    // MARK: - Vintage

    func selectLook(_ newLook: FilmLook) {
        guard newLook != look else { return }
        look = newLook
        aspect = newLook.aspect
        frameStyle = newLook.frame
        dateStamp = newLook.dateStamp
        flashOn = newLook.flash && capabilities.hasFlash
        pipeline.config.seed = UInt64.random(in: 0...UInt64.max)
        updatePreviewConfig()
        saveSettings()
    }

    func setAspect(_ newAspect: AspectRatio) {
        aspect = newAspect
        updatePreviewConfig()
        saveSettings()
    }

    func setDateStamp(_ enabled: Bool) {
        dateStamp = enabled
        updatePreviewConfig()
        saveSettings()
    }

    private func captureVintage() {
        isCapturing = true
        var options = CaptureOptions()
        options.format = .heif
        options.megapixels = 12
        options.priority = .balanced
        options.flash = flashOn ? .on : .off
        let look = self.look
        let aspect = self.aspect
        let frame = self.frameStyle
        let keepUnframed = self.keepUnframedCopy
        let stamp = self.dateStamp
        controller.capture(options, onShutter: { [weak self] in
            DispatchQueue.main.async { self?.shutterTick += 1 }
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                DispatchQueue.main.async {
                    self.isCapturing = false
                    self.showToast(error.localizedDescription)
                }
            case .success(let images):
                guard let processed = images.first(where: { !$0.isRAW }) else {
                    DispatchQueue.main.async { self.isCapturing = false }
                    return
                }
                self.developQueue.async {
                    self.developAndSave(data: processed.data, look: look, aspect: aspect, frame: frame,
                                        keepUnframed: keepUnframed, dateStamp: stamp)
                }
            }
        }
    }

    /// Développe une photo avec une pellicule, ajoute le cadre et enregistre.
    private func developAndSave(data: Data, look: FilmLook, aspect: AspectRatio, frame: FrameStyle,
                                keepUnframed: Bool, dateStamp: Bool, openReview: Bool = false) {
        guard let input = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            DispatchQueue.main.async {
                self.isCapturing = false
                self.showToast("Image illisible.")
            }
            return
        }
        let date = Self.captureDate(from: input.properties) ?? Date()
        var options = FilmRenderer.Options(aspect: aspect)
        options.dateStamp = dateStamp
        options.date = date
        options.seed = UInt64.random(in: 0...UInt64.max)
        let developed = FilmRenderer.shared.render(input, look: look, options: options)
        guard let cg = ImageEncoder.cgImage(from: developed) else {
            DispatchQueue.main.async {
                self.isCapturing = false
                self.showToast("Le développement a échoué.")
            }
            return
        }
        let photo = DevelopedPhoto(image: cg, metadata: input.properties, look: look, date: date)
        let thumbnail = ImageEncoder.thumbnail(cg)
        DispatchQueue.main.async {
            self.lastDeveloped = photo
            self.lastThumbnail = thumbnail
            self.isCapturing = false
            if openReview { self.review = photo }
        }
        if openReview { return }
        save(photo, frame: frame, alsoUnframed: keepUnframed)
    }

    /// Enregistre une photo développée avec le cadre choisi (et éventuellement sans cadre).
    func save(_ photo: DevelopedPhoto, frame: FrameStyle, alsoUnframed: Bool = false, completion: ((Bool) -> Void)? = nil) {
        developQueue.async {
            var payloads: [Data] = []
            let caption = FrameRenderer.Caption(filmName: photo.look.name, iso: photo.look.iso, date: photo.date)
            let framed = FrameRenderer.apply(frame, to: photo.image, caption: caption)
            if let data = ImageEncoder.encode(framed, metadata: photo.metadata) { payloads.append(data) }
            if alsoUnframed && frame != .none, let data = ImageEncoder.encode(photo.image, metadata: photo.metadata) {
                payloads.append(data)
            }
            Task {
                do {
                    for data in payloads { try await PhotoLibrary.saveImage(data) }
                    await MainActor.run { completion?(true) }
                } catch {
                    await MainActor.run {
                        self.showToast(error.localizedDescription)
                        completion?(false)
                    }
                }
            }
        }
    }

    /// Image rendue avec un cadre (pour l'aperçu de l'écran de revue).
    func framedPreview(_ photo: DevelopedPhoto, frame: FrameStyle) async -> UIImage {
        await withCheckedContinuation { continuation in
            developQueue.async {
                let small = ImageEncoder.thumbnail(photo.image, maxSide: 1400)
                guard let cg = small.cgImage else {
                    continuation.resume(returning: small)
                    return
                }
                let caption = FrameRenderer.Caption(filmName: photo.look.name, iso: photo.look.iso, date: photo.date)
                continuation.resume(returning: UIImage(cgImage: FrameRenderer.apply(frame, to: cg, caption: caption)))
            }
        }
    }

    /// Développe une photo de la photothèque avec la pellicule courante puis ouvre l'écran de revue.
    func developImported(_ data: Data) {
        isCapturing = true
        let look = self.look, aspect = self.aspect, stamp = self.dateStamp
        developQueue.async {
            self.developAndSave(data: data, look: look, aspect: aspect, frame: .none, keepUnframed: false,
                                dateStamp: stamp, openReview: true)
        }
    }

    private static func captureDate(from properties: [String: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let string = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: string)
    }

    // MARK: - Pro : scènes

    func applyScene(_ newScene: ProScene) {
        scene = newScene
        showToast(newScene.tip, duration: 4)
        var c = ManualControls()
        let wide = lenses.first { $0.kind == .wide }
        let tele = lenses.filter { $0.kind == .telephoto }.max { $0.zoom < $1.zoom }
        let ultra = lenses.first { $0.kind == .ultraWide }

        switch newScene {
        case .manual:
            drive = .single
            timerSeconds = 0
            peaking = false
            setLongExposure(false)
            controls = c
            controller.apply(c)

        case .astro:
            drive = .stack
            stackFrames = 20
            stackLighten = false
            stackAlign = false
            timerSeconds = 3
            format = .raw
            showLevel = true
            let configure: (DeviceCapabilities) -> Void = { [weak self] _ in
                guard let self else { return }
                self.setLongExposure(true) { caps in
                    c.focusAuto = false
                    c.lensPosition = 1
                    c.shutterAuto = false
                    c.shutter = caps.maxShutter
                    c.isoAuto = false
                    c.iso = min(caps.maxISO, 2500)
                    c.whiteBalanceAuto = false
                    c.temperature = 4200
                    self.controls = c
                    self.controller.apply(c)
                }
            }
            if let wide, activeLens != wide { select(lens: wide, then: configure) } else { configure(capabilities) }

        case .night:
            drive = .stack
            stackFrames = 8
            stackLighten = false
            stackAlign = true
            timerSeconds = 0
            format = .raw
            c.shutterAuto = false
            c.shutter = 1.0 / 8
            c.isoAuto = true
            let configure: (DeviceCapabilities) -> Void = { [weak self] _ in
                guard let self else { return }
                self.setLongExposure(false)
                self.controls = c
                self.controller.apply(c)
            }
            if let wide, activeLens != wide { select(lens: wide, then: configure) } else { configure(capabilities) }

        case .portrait:
            drive = .single
            timerSeconds = 0
            format = .rawPlusHEIF
            setLongExposure(false)
            controls = c
            if let tele, tele.zoom >= 1.8 {
                select(lens: tele) { [weak self] _ in self?.controller.apply(c) }
            } else if let wide {
                select(lens: wide) { [weak self] _ in
                    self?.controller.apply(c)
                    self?.controller.setZoom(2)
                }
            }

        case .landscape:
            drive = .single
            timerSeconds = 2
            format = .raw
            showGrid = true
            showLevel = true
            setLongExposure(false)
            let configure: (DeviceCapabilities) -> Void = { [weak self] caps in
                guard let self else { return }
                c.isoAuto = false
                c.iso = caps.minISO
                self.megapixels = caps.megapixelOptions.max() ?? 12
                self.controls = c
                self.controller.apply(c)
            }
            if let wide, activeLens != wide { select(lens: wide, then: configure) } else { configure(capabilities) }

        case .sport:
            drive = .burst
            timerSeconds = 0
            format = .heif
            megapixels = 12
            setLongExposure(false)
            c.autoShutterLimit = 1.0 / 1000
            controls = c
            let target = tele ?? wide
            if let target, activeLens != target {
                select(lens: target) { [weak self] _ in self?.controller.apply(c) }
            } else {
                controller.apply(c)
            }

        case .macro:
            drive = .single
            timerSeconds = 0
            peaking = true
            setLongExposure(false)
            controls = c
            if let ultra {
                select(lens: ultra) { [weak self] _ in
                    self?.controller.apply(c)
                    self?.controller.setZoom(2)
                }
            } else {
                controller.apply(c)
                showToast("Pas d'ultra grand-angle sur cet iPhone : la macro sera limitée par la distance minimale de mise au point.", duration: 4)
            }
        }
        updatePreviewConfig()
        saveSettings()
    }

    func setLongExposure(_ enabled: Bool, then completion: ((DeviceCapabilities) -> Void)? = nil) {
        guard enabled != longExposureFormat || completion != nil else { return }
        longExposureFormat = enabled
        controller.setLongExposureFormat(enabled) { [weak self] caps in
            self?.capabilities = caps
            completion?(caps)
        }
    }

    func updateControls(_ change: (inout ManualControls) -> Void) {
        change(&controls)
        controller.apply(controls)
    }

    func updateProRAW() {
        // Le ProRAW n'est utile qu'en vue par vue / rafale (bracketing et empilement utilisent le RAW Bayer).
        let wanted = mode == .pro && preferProRAW && format.isRAW && capabilities.supportsProRAW
            && (drive == .single || drive == .burst)
        guard wanted != capabilities.proRAWEnabled else { return }
        controller.setProRAW(wanted) { [weak self] caps in self?.capabilities = caps }
    }

    func settingsChanged() {
        updatePreviewConfig()
        updateProRAW()
        saveSettings()
    }

    // MARK: - Déclencheur

    func shutterPressed() {
        guard status == .running, !isCapturing, countdown == nil else { return }
        if mode == .vintage {
            captureVintage()
            return
        }
        if drive == .burst { return } // géré par shutterDown / shutterUp
        if timerSeconds > 0 {
            startCountdown(timerSeconds) { [weak self] in self?.capturePro() }
        } else {
            capturePro()
        }
    }

    func shutterDown() {
        guard mode == .pro, drive == .burst, status == .running else { return }
        isCapturing = true
        controller.startBurst(proCaptureOptions(), onShutter: { [weak self] in
            DispatchQueue.main.async { self?.shutterTick += 1 }
        }) { [weak self] images in
            self?.saveProImages(images)
        }
    }

    func shutterUp() {
        guard mode == .pro, drive == .burst else { return }
        controller.stopBurst()
        isCapturing = false
    }

    func cancelCapture() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        controller.cancelStack()
    }

    private func startCountdown(_ seconds: Int, action: @escaping () -> Void) {
        countdownTask?.cancel()
        countdownTask = Task { @MainActor in
            for remaining in stride(from: seconds, to: 0, by: -1) {
                self.countdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled {
                    self.countdown = nil
                    return
                }
            }
            self.countdown = nil
            action()
        }
    }

    private func proCaptureOptions() -> CaptureOptions {
        var options = CaptureOptions()
        options.format = format
        options.preferProRAW = preferProRAW
        options.megapixels = megapixels
        options.flash = capabilities.hasFlash ? proFlash : .off
        options.priority = .quality
        return options
    }

    private func capturePro() {
        isCapturing = true
        let onShutter: () -> Void = { [weak self] in
            DispatchQueue.main.async { self?.shutterTick += 1 }
        }
        switch drive {
        case .single, .burst:
            controller.capture(proCaptureOptions(), onShutter: onShutter) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let images): self.saveProImages(images)
                case .failure(let error): DispatchQueue.main.async { self.showToast(error.localizedDescription) }
                }
                DispatchQueue.main.async { self.isCapturing = false }
            }

        case .bracket:
            let s = bracketStep
            controller.captureBracket(proCaptureOptions(), biases: [-s, 0, s], onShutter: onShutter) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let images):
                    for image in images { self.saveProImages([image], announce: false) }
                    DispatchQueue.main.async { self.showToast("\(images.count) poses enregistrées : fusionnez-les en HDR dans Lightroom.") }
                case .failure(let error):
                    DispatchQueue.main.async { self.showToast(error.localizedDescription) }
                }
                DispatchQueue.main.async { self.isCapturing = false }
            }

        case .stack:
            stackProgress = 0
            controller.captureStack(frames: stackFrames, mode: stackLighten ? .lighten : .mean, align: stackAlign,
                                    onShutter: onShutter,
                                    progress: { [weak self] done in self?.stackProgress = done }) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let dng):
                    self.saveDNG(dng)
                    DispatchQueue.main.async { self.showToast("DNG empilé enregistré.") }
                case .failure(let error):
                    DispatchQueue.main.async { self.showToast(error.localizedDescription) }
                }
                DispatchQueue.main.async {
                    self.stackProgress = nil
                    self.isCapturing = false
                }
            }
        }
    }

    private func saveDNG(_ dng: Data) {
        developQueue.async {
            let thumbnail = Self.thumbnail(from: dng)
            Task {
                do {
                    try await PhotoLibrary.saveRAW(dng: dng)
                    await MainActor.run { if let thumbnail { self.lastThumbnail = thumbnail } }
                } catch {
                    await MainActor.run { self.showToast(error.localizedDescription) }
                }
            }
        }
    }

    /// Enregistre les fichiers d'une prise Pro (DNG seul, DNG+HEIF couplés, ou HEIF).
    private func saveProImages(_ images: [CapturedImage], announce: Bool = true) {
        let raw = images.first { $0.isRAW }
        let processed = images.first { !$0.isRAW }
        let scene = self.scene
        let blur = self.portraitBlur
        developQueue.async {
            let thumbnail = processed.flatMap { Self.thumbnail(from: $0.data) } ?? raw.flatMap { Self.thumbnail(from: $0.data) }
            var portrait: Data?
            if scene == .portrait, let processed,
               let input = CIImage(data: processed.data, options: [.applyOrientationProperty: true]),
               let blurred = PortraitRenderer.apply(to: input, strength: blur),
               let cg = ImageEncoder.cgImage(from: blurred) {
                portrait = ImageEncoder.encode(cg, metadata: processed.metadata)
            }
            Task {
                do {
                    if let raw {
                        try await PhotoLibrary.saveRAW(dng: raw.data, processed: processed?.data)
                    } else if let processed {
                        try await PhotoLibrary.saveImage(processed.data)
                    }
                    if let portrait { try await PhotoLibrary.saveImage(portrait) }
                    await MainActor.run {
                        if let thumbnail { self.lastThumbnail = thumbnail }
                        if announce, let raw {
                            self.showToast(raw.isProRAW ? "ProRAW (DNG) enregistré" : "RAW (DNG) enregistré", duration: 1.2)
                        }
                    }
                } catch {
                    await MainActor.run { self.showToast(error.localizedDescription) }
                }
            }
        }
    }

    private static func thumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 300,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: - Messages

    func showToast(_ message: String, duration: Double = 2.5) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            if !Task.isCancelled { self.toast = nil }
        }
    }

    // MARK: - Préférences

    private func restoreSettings() {
        if let raw = defaults.string(forKey: "mode"), let m = Mode(rawValue: raw) { mode = m }
        if let id = defaults.string(forKey: "look"), let l = FilmLook.look(withID: id) { look = l }
        aspect = defaults.string(forKey: "aspect").flatMap(AspectRatio.init(rawValue:)) ?? look.aspect
        frameStyle = defaults.string(forKey: "frame").flatMap(FrameStyle.init(rawValue:)) ?? look.frame
        dateStamp = defaults.object(forKey: "dateStamp") as? Bool ?? look.dateStamp
        keepUnframedCopy = defaults.bool(forKey: "keepUnframed")
        useFrontCamera = defaults.bool(forKey: "front")
        if let raw = defaults.string(forKey: "format"), let f = PhotoFormat(rawValue: raw) { format = f }
        preferProRAW = defaults.object(forKey: "proRAW") as? Bool ?? true
        let mp = defaults.integer(forKey: "megapixels")
        megapixels = mp > 0 ? mp : 12
        showGrid = defaults.object(forKey: "grid") as? Bool ?? true
        showLevel = defaults.object(forKey: "level") as? Bool ?? true
        showHistogram = defaults.object(forKey: "histogram") as? Bool ?? true
    }

    func saveSettings() {
        defaults.set(mode.rawValue, forKey: "mode")
        defaults.set(look.id, forKey: "look")
        defaults.set(aspect.rawValue, forKey: "aspect")
        defaults.set(frameStyle.rawValue, forKey: "frame")
        defaults.set(dateStamp, forKey: "dateStamp")
        defaults.set(keepUnframedCopy, forKey: "keepUnframed")
        defaults.set(useFrontCamera, forKey: "front")
        defaults.set(format.rawValue, forKey: "format")
        defaults.set(preferProRAW, forKey: "proRAW")
        defaults.set(megapixels, forKey: "megapixels")
        defaults.set(showGrid, forKey: "grid")
        defaults.set(showLevel, forKey: "level")
        defaults.set(showHistogram, forKey: "histogram")
    }
}
