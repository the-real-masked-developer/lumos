import AVFoundation
import CoreImage
import UIKit

/// Pilote AVFoundation : session, objectifs physiques, réglages manuels et prises de vue.
///
/// Toutes les opérations de configuration s'exécutent sur `sessionQueue`.
/// Les images du viseur arrivent sur `videoQueue` via `frameHandler`.
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "lumos.camera.session")
    private let videoQueue = DispatchQueue(label: "lumos.camera.video", qos: .userInteractive)
    private let processingQueue = DispatchQueue(label: "lumos.camera.processing", qos: .userInitiated)

    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]
    private var isConfigured = false

    private var controls = ManualControls()
    private var priorityTimer: DispatchSourceTimer?
    private var burstActive = false
    private var stackCancelled = false

    private let deviceLock = NSLock()
    private var _device: AVCaptureDevice?
    /// Objectif actif (lecture sûre depuis n'importe quel fil).
    var device: AVCaptureDevice? {
        deviceLock.lock()
        defer { deviceLock.unlock() }
        return _device
    }

    /// Appelé sur la file vidéo pour chaque image du viseur.
    var frameHandler: ((CMSampleBuffer, Lens.Kind) -> Void)?
    private var activeKind: Lens.Kind = .wide

    // MARK: - Autorisation & configuration

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Liste des objectifs physiques disponibles, avec leur grossissement.
    static func availableLenses() -> [Lens] {
        let back = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back).devices
        let wideFOV = back.first { $0.deviceType == .builtInWideAngleCamera }?.activeFormat.videoFieldOfView ?? 70
        func zoom(of device: AVCaptureDevice) -> Double {
            let a = Double(wideFOV) * .pi / 360
            let b = Double(device.activeFormat.videoFieldOfView) * .pi / 360
            guard b > 0 else { return 1 }
            return tan(a) / tan(b)
        }
        var lenses: [Lens] = back.map { device in
            let kind: Lens.Kind
            switch device.deviceType {
            case .builtInUltraWideCamera: kind = .ultraWide
            case .builtInTelephotoCamera: kind = .telephoto
            default: kind = .wide
            }
            return Lens(id: device.uniqueID, kind: kind, zoom: kind == .wide ? 1 : zoom(of: device))
        }
        lenses.sort { $0.zoom < $1.zoom }
        if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            lenses.append(Lens(id: front.uniqueID, kind: .front, zoom: 1))
        }
        return lenses
    }

    /// Configure la session avec l'objectif demandé et démarre le flux.
    func start(with lens: Lens, completion: @escaping (DeviceCapabilities) -> Void) {
        sessionQueue.async {
            if !self.isConfigured {
                self.configureSession()
            }
            self.switchInput(to: lens)
            if !self.session.isRunning {
                self.session.startRunning()
            }
            let caps = self.capabilities()
            DispatchQueue.main.async { completion(caps) }
        }
    }

    func stop() {
        sessionQueue.async {
            self.burstActive = false
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        if videoOutput.availableVideoPixelFormatTypes.contains(fullRange) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: fullRange]
        }
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }
        session.commitConfiguration()
        isConfigured = true
    }

    func selectLens(_ lens: Lens, completion: @escaping (DeviceCapabilities) -> Void) {
        sessionQueue.async {
            self.switchInput(to: lens)
            let caps = self.capabilities()
            DispatchQueue.main.async { completion(caps) }
        }
    }

    private func switchInput(to lens: Lens) {
        guard let device = AVCaptureDevice(uniqueID: lens.id) else { return }
        if input?.device.uniqueID == device.uniqueID { return }
        session.beginConfiguration()
        let previous = input
        if let previous { session.removeInput(previous) }
        session.sessionPreset = .photo
        do {
            let newInput = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(newInput) {
                session.addInput(newInput)
                input = newInput
            } else if let previous {
                session.addInput(previous)
            }
        } catch {
            if let previous, session.canAddInput(previous) { session.addInput(previous) }
        }
        configurePhotoOutput()
        session.commitConfiguration()

        guard let active = input?.device else { return }
        deviceLock.lock()
        _device = active
        deviceLock.unlock()
        activeKind = lens.kind
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: active, previewLayer: nil)
        configureDefaults(active)
        applyControlsLocked(controls)
    }

    private func configurePhotoOutput() {
        guard let device = input?.device else { return }
        let dims = device.activeFormat.supportedMaxPhotoDimensions
        if let largest = dims.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            photoOutput.maxPhotoDimensions = largest
        }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if !photoOutput.isAppleProRAWSupported {
            photoOutput.isAppleProRAWEnabled = false
        }
    }

    private func configureDefaults(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.unlockForConfiguration()
        } catch {}
    }

    /// Active ou non l'Apple ProRAW (opération lente : reconfigure le pipeline).
    func setProRAW(_ enabled: Bool, completion: @escaping (DeviceCapabilities) -> Void) {
        sessionQueue.async {
            if self.photoOutput.isAppleProRAWSupported && self.photoOutput.isAppleProRAWEnabled != enabled {
                self.session.beginConfiguration()
                self.photoOutput.isAppleProRAWEnabled = enabled
                self.session.commitConfiguration()
            }
            let caps = self.capabilities()
            DispatchQueue.main.async { completion(caps) }
        }
    }

    /// Choisit le format capteur autorisant les poses les plus longues (astrophotographie).
    func setLongExposureFormat(_ enabled: Bool, completion: @escaping (DeviceCapabilities) -> Void) {
        sessionQueue.async {
            guard let device = self.input?.device else { return }
            if enabled {
                let candidates = device.formats.filter { format in
                    let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
                    let isYUV = subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                        || subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    let bigEnough = format.supportedMaxPhotoDimensions.contains { Int($0.width) * Int($0.height) >= 11_000_000 }
                    return isYUV && bigEnough
                }
                if let best = candidates.max(by: { $0.maxExposureDuration.seconds < $1.maxExposureDuration.seconds }),
                   best.maxExposureDuration.seconds > device.activeFormat.maxExposureDuration.seconds + 0.01 {
                    self.session.beginConfiguration()
                    do {
                        try device.lockForConfiguration()
                        device.activeFormat = best
                        device.unlockForConfiguration()
                    } catch {}
                    self.configurePhotoOutput()
                    self.session.commitConfiguration()
                    self.applyControlsLocked(self.controls)
                }
            } else if self.session.sessionPreset != .photo {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                self.configurePhotoOutput()
                self.session.commitConfiguration()
                self.applyControlsLocked(self.controls)
            }
            let caps = self.capabilities()
            DispatchQueue.main.async { completion(caps) }
        }
    }

    private func capabilities() -> DeviceCapabilities {
        var caps = DeviceCapabilities()
        guard let device = input?.device else { return caps }
        let format = device.activeFormat
        caps.minISO = format.minISO
        caps.maxISO = format.maxISO
        caps.minShutter = format.minExposureDuration.seconds
        caps.maxShutter = format.maxExposureDuration.seconds
        caps.minBias = device.minExposureTargetBias
        caps.maxBias = device.maxExposureTargetBias
        caps.maxWhiteBalanceGain = device.maxWhiteBalanceGain
        caps.minZoom = device.minAvailableVideoZoomFactor
        caps.maxZoom = min(device.maxAvailableVideoZoomFactor, 15)
        caps.supportsManualFocus = device.isLockingFocusWithCustomLensPositionSupported
        caps.minimumFocusDistance = device.minimumFocusDistance
        caps.hasFlash = device.hasFlash
        caps.supportsProRAW = photoOutput.isAppleProRAWSupported
        caps.proRAWEnabled = photoOutput.isAppleProRAWEnabled
        caps.supportsBayerRAW = photoOutput.availableRawPhotoPixelFormatTypes.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        let mps = format.supportedMaxPhotoDimensions.map { Int((Double($0.width) * Double($0.height) / 1_000_000).rounded()) }
        caps.megapixelOptions = Array(Set(mps)).sorted()
        if caps.megapixelOptions.isEmpty { caps.megapixelOptions = [12] }
        caps.maxBracketCount = photoOutput.maxBracketedCapturePhotoCount
        return caps
    }

    // MARK: - Réglages

    func apply(_ newControls: ManualControls) {
        sessionQueue.async {
            self.controls = newControls
            self.applyControlsLocked(newControls)
        }
    }

    private func applyControlsLocked(_ c: ManualControls) {
        guard let device = input?.device else { return }
        do {
            try device.lockForConfiguration()
        } catch { return }
        defer { device.unlockForConfiguration() }
        let format = device.activeFormat

        // Exposition
        if c.isoAuto && c.shutterAuto {
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if let limit = c.autoShutterLimit {
                let clamped = min(max(limit, format.minExposureDuration.seconds), format.maxExposureDuration.seconds)
                device.activeMaxExposureDuration = CMTime(secondsValue: clamped)
            } else {
                device.activeMaxExposureDuration = .invalid
            }
            device.setExposureTargetBias(min(max(c.bias, device.minExposureTargetBias), device.maxExposureTargetBias), completionHandler: nil)
            stopPriorityLoop()
        } else if device.isExposureModeSupported(.custom) {
            let iso = c.isoAuto ? device.iso : c.iso
            let shutter = c.shutterAuto ? device.exposureDuration.seconds : c.shutter
            device.setExposureModeCustom(duration: clampDuration(shutter, format), iso: clampISO(iso, format), completionHandler: nil)
            if c.isoAuto || c.shutterAuto {
                startPriorityLoop()
            } else {
                stopPriorityLoop()
            }
        }

        // Mise au point
        if c.focusAuto {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        } else if device.isLockingFocusWithCustomLensPositionSupported {
            device.setFocusModeLocked(lensPosition: min(max(c.lensPosition, 0), 1), completionHandler: nil)
        }

        // Balance des blancs
        if c.whiteBalanceAuto {
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        } else if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: c.temperature, tint: c.tint)
            let gains = clampGains(device.deviceWhiteBalanceGains(for: values), max: device.maxWhiteBalanceGain)
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        }
    }

    private func clampDuration(_ seconds: Double, _ format: AVCaptureDevice.Format) -> CMTime {
        let s = min(max(seconds, format.minExposureDuration.seconds), format.maxExposureDuration.seconds)
        return CMTime(secondsValue: s)
    }

    private func clampISO(_ iso: Float, _ format: AVCaptureDevice.Format) -> Float {
        min(max(iso, format.minISO), format.maxISO)
    }

    private func clampGains(_ g: AVCaptureDevice.WhiteBalanceGains, max maxGain: Float) -> AVCaptureDevice.WhiteBalanceGains {
        var gains = g
        gains.redGain = min(max(gains.redGain, 1), maxGain)
        gains.greenGain = min(max(gains.greenGain, 1), maxGain)
        gains.blueGain = min(max(gains.blueGain, 1), maxGain)
        return gains
    }

    /// Priorité vitesse / priorité ISO : boucle de régulation sur la mesure de la cellule.
    private func startPriorityLoop() {
        guard priorityTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: sessionQueue)
        timer.schedule(deadline: .now() + 0.2, repeating: 0.12)
        timer.setEventHandler { [weak self] in self?.priorityStep() }
        timer.resume()
        priorityTimer = timer
    }

    private func stopPriorityLoop() {
        priorityTimer?.cancel()
        priorityTimer = nil
    }

    private func priorityStep() {
        let c = controls
        guard let device = input?.device, device.exposureMode == .custom, !device.isAdjustingExposure,
              c.isoAuto != c.shutterAuto else { return }
        let error = device.exposureTargetOffset - c.bias
        guard abs(error) > 0.08 else { return }
        let factor = pow(2, Double(-error) * 0.7)
        let format = device.activeFormat
        do {
            try device.lockForConfiguration()
        } catch { return }
        if c.isoAuto {
            let iso = clampISO(device.iso * Float(factor), format)
            if abs(iso - device.iso) / max(device.iso, 1) > 0.02 {
                device.setExposureModeCustom(duration: device.exposureDuration, iso: iso, completionHandler: nil)
            }
        } else {
            let current = device.exposureDuration.seconds
            let target = clampDuration(current * factor, format)
            if abs(target.seconds - current) / max(current, 0.000_001) > 0.02 {
                device.setExposureModeCustom(duration: target, iso: device.iso, completionHandler: nil)
            }
        }
        device.unlockForConfiguration()
    }

    func setZoom(_ factor: CGFloat) {
        sessionQueue.async {
            guard let device = self.input?.device else { return }
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor), min(device.maxAvailableVideoZoomFactor, 15))
                device.unlockForConfiguration()
            } catch {}
        }
    }

    /// Mise au point et mesure sur un point (coordonnées capteur 0…1).
    func focus(at point: CGPoint, focusLocked: Bool) {
        sessionQueue.async {
            guard let device = self.input?.device else { return }
            do {
                try device.lockForConfiguration()
                if !focusLocked, device.isFocusPointOfInterestSupported, self.controls.focusAuto {
                    device.focusPointOfInterest = point
                    if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
                }
                if device.isExposurePointOfInterestSupported, device.exposureMode != .custom {
                    device.exposurePointOfInterest = point
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    /// Valeurs courantes de l'objectif (sûr depuis le fil principal).
    func readout() -> ExposureReadout? {
        guard let device else { return nil }
        var r = ExposureReadout()
        r.iso = device.iso
        r.shutter = device.exposureDuration.seconds
        r.meterOffset = device.exposureTargetOffset
        r.bias = device.exposureTargetBias
        r.lensPosition = device.lensPosition
        r.zoom = device.videoZoomFactor
        let values = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains)
        r.temperature = values.temperature
        r.tint = values.tint
        return r
    }

    // MARK: - Prise de vue

    private func rawFormat(proRAW: Bool) -> OSType? {
        let types = photoOutput.availableRawPhotoPixelFormatTypes
        if proRAW, photoOutput.isAppleProRAWEnabled,
           let pro = types.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
            return pro
        }
        return types.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    private func dimensions(megapixels: Int) -> CMVideoDimensions {
        guard let device = input?.device else { return photoOutput.maxPhotoDimensions }
        let all = device.activeFormat.supportedMaxPhotoDimensions.sorted {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }
        let target = Double(megapixels) * 1_150_000
        return all.last { Double($0.width) * Double($0.height) <= target } ?? all.first ?? photoOutput.maxPhotoDimensions
    }

    private func makeSettings(_ options: CaptureOptions) -> AVCapturePhotoSettings {
        var settings: AVCapturePhotoSettings
        var isBayer = false
        let processedCodec: AVVideoCodecType = (!options.jpeg && photoOutput.availablePhotoCodecTypes.contains(.hevc)) ? .hevc : .jpeg
        if options.format.isRAW, let rawType = rawFormat(proRAW: options.preferProRAW) {
            isBayer = AVCapturePhotoOutput.isBayerRAWPixelFormat(rawType)
            if options.format == .rawPlusHEIF {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawType, processedFormat: [AVVideoCodecKey: processedCodec])
            } else {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawType)
            }
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: processedCodec])
        }
        settings.maxPhotoDimensions = dimensions(megapixels: isBayer ? 12 : options.megapixels)
        if photoOutput.supportedFlashModes.contains(options.flash) {
            settings.flashMode = options.flash
        }
        var priority = isBayer ? .speed : options.priority
        if priority.rawValue > photoOutput.maxPhotoQualityPrioritization.rawValue {
            priority = photoOutput.maxPhotoQualityPrioritization
        }
        settings.photoQualityPrioritization = priority
        return settings
    }

    private func updateRotation() {
        guard let connection = photoOutput.connection(with: .video), let coordinator = rotationCoordinator else { return }
        let angle = coordinator.videoRotationAngleForHorizonLevelCapture
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    private func perform(_ settings: AVCapturePhotoSettings, delegate: PhotoCaptureDelegate) {
        let id = settings.uniqueID
        let finish = delegate.completion
        delegate.completion = { [weak self] d in
            self?.sessionQueue.async { self?.inFlight[id] = nil }
            finish?(d)
        }
        inFlight[id] = delegate
        photoOutput.capturePhoto(with: settings, delegate: delegate)
    }

    /// Prise de vue simple (ou RAW+HEIF).
    func capture(_ options: CaptureOptions, onShutter: (() -> Void)? = nil, completion: @escaping (Result<[CapturedImage], Error>) -> Void) {
        sessionQueue.async {
            guard self.session.isRunning, self.input != nil else {
                completion(.failure(CameraError.notConfigured))
                return
            }
            let settings = self.makeSettings(options)
            self.updateRotation()
            let delegate = PhotoCaptureDelegate()
            delegate.onShutter = onShutter
            delegate.completion = { d in
                if let error = d.error, d.images.isEmpty {
                    completion(.failure(error))
                } else {
                    completion(.success(d.images))
                }
            }
            self.perform(settings, delegate: delegate)
        }
    }

    /// Bracketing d'exposition (ex. −2, 0, +2 IL) : un fichier par pose, à fusionner en HDR dans Lightroom.
    func captureBracket(_ options: CaptureOptions, biases: [Float], onShutter: (() -> Void)? = nil,
                        completion: @escaping (Result<[CapturedImage], Error>) -> Void) {
        sessionQueue.async {
            guard self.session.isRunning, let device = self.input?.device else {
                completion(.failure(CameraError.notConfigured))
                return
            }
            let count = min(biases.count, max(1, self.photoOutput.maxBracketedCapturePhotoCount))
            let selected = Array(biases.prefix(count))
            let brackets: [AVCaptureBracketedStillImageSettings]
            if device.exposureMode == .custom {
                let format = device.activeFormat
                brackets = selected.map { bias in
                    AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                        exposureDuration: self.clampDuration(device.exposureDuration.seconds * pow(2, Double(bias)), format),
                        iso: device.iso)
                }
            } else {
                brackets = selected.map { AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0) }
            }
            let rawType: OSType = options.format.isRAW ? (self.rawFormat(proRAW: false) ?? 0) : 0
            let processed: [String: Any]? = rawType == 0 ? [AVVideoCodecKey: AVVideoCodecType.hevc] : nil
            let settings = AVCapturePhotoBracketSettings(rawPixelFormatType: rawType, processedFormat: processed, bracketedSettings: brackets)
            settings.maxPhotoDimensions = self.dimensions(megapixels: 12)
            settings.photoQualityPrioritization = .speed
            self.updateRotation()
            let delegate = PhotoCaptureDelegate()
            delegate.onShutter = onShutter
            delegate.completion = { d in
                if let error = d.error, d.images.isEmpty {
                    completion(.failure(error))
                } else {
                    completion(.success(d.images))
                }
            }
            self.perform(settings, delegate: delegate)
        }
    }

    /// Rafale : enchaîne les prises tant que `stopBurst()` n'est pas appelé.
    func startBurst(_ options: CaptureOptions, onShutter: (() -> Void)? = nil, onImages: @escaping ([CapturedImage]) -> Void) {
        sessionQueue.async {
            self.burstActive = true
            self.burstStep(options, onShutter: onShutter, onImages: onImages)
        }
    }

    func stopBurst() {
        sessionQueue.async { self.burstActive = false }
    }

    private func burstStep(_ options: CaptureOptions, onShutter: (() -> Void)?, onImages: @escaping ([CapturedImage]) -> Void) {
        guard burstActive, session.isRunning else { return }
        var opts = options
        opts.priority = .speed
        let settings = makeSettings(opts)
        updateRotation()
        let delegate = PhotoCaptureDelegate()
        var scheduledNext = false
        delegate.onShutter = { [weak self] in
            onShutter?()
            // On relance dès que l'obturateur est libre, sans attendre le traitement
            self?.sessionQueue.async {
                guard let self, !scheduledNext, self.inFlight.count < 4 else { return }
                scheduledNext = true
                self.burstStep(options, onShutter: onShutter, onImages: onImages)
            }
        }
        delegate.completion = { [weak self] d in
            if !d.images.isEmpty { onImages(d.images) }
            self?.sessionQueue.async {
                guard let self, !scheduledNext else { return }
                scheduledNext = true
                self.burstStep(options, onShutter: onShutter, onImages: onImages)
            }
        }
        perform(settings, delegate: delegate)
    }

    /// Empilement de poses RAW Bayer → un DNG (astro, nuit).
    func captureStack(frames: Int, mode: RawStacker.Mode, align: Bool,
                      onShutter: (() -> Void)? = nil,
                      progress: @escaping (Int) -> Void,
                      completion: @escaping (Result<Data, Error>) -> Void) {
        sessionQueue.async {
            guard self.session.isRunning, let rawType = self.rawFormat(proRAW: false) else {
                completion(.failure(CameraError.rawUnavailable))
                return
            }
            self.stackCancelled = false
            self.updateRotation()
            let stacker = RawStacker(mode: mode, align: align)
            var stackError: Error?
            var done = 0
            let exposure = self.input?.device.exposureDuration.seconds ?? 0
            let processing = self.processingQueue

            func finish() {
                processing.async {
                    guard stacker.frameCount > 0 else {
                        completion(.failure(stackError ?? RawStacker.StackError.noFrames))
                        return
                    }
                    let label = mode == .mean ? "moyenne" : "éclaircir"
                    let comment = "Lumos : empilement de \(stacker.frameCount) poses RAW de \(ShutterFormatter.string(exposure)) (\(label))"
                    do {
                        completion(.success(try stacker.makeDNG(comment: comment)))
                    } catch {
                        completion(.failure(error))
                    }
                }
            }

            func next() {
                let settings = AVCapturePhotoSettings(rawPixelFormatType: rawType)
                settings.maxPhotoDimensions = self.dimensions(megapixels: 12)
                settings.photoQualityPrioritization = .speed
                let delegate = PhotoCaptureDelegate()
                delegate.onShutter = onShutter
                delegate.photoHandler = { photo in
                    processing.sync {
                        do {
                            try stacker.add(photo)
                        } catch {
                            stackError = error
                        }
                    }
                }
                delegate.completion = { d in
                    self.sessionQueue.async {
                        done += 1
                        let failed = d.error != nil || stackError != nil
                        if let error = d.error { stackError = error }
                        DispatchQueue.main.async { progress(done) }
                        if done < frames && !self.stackCancelled && !failed {
                            next()
                        } else {
                            finish()
                        }
                    }
                }
                self.perform(settings, delegate: delegate)
            }
            next()
        }
    }

    func cancelStack() {
        sessionQueue.async { self.stackCancelled = true }
    }

    // MARK: - Flux vidéo

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frameHandler?(sampleBuffer, activeKind)
    }
}
