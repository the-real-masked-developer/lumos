import AVFoundation

/// Délégué d'une prise de vue (simple, RAW+HEIF, bracketing ou pose d'empilement).
final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    /// Appelé quand l'obturateur se déclenche (animation, son…).
    var onShutter: (() -> Void)?
    /// Si défini, reçoit chaque `AVCapturePhoto` au lieu de le convertir en données.
    var photoHandler: ((AVCapturePhoto) -> Void)?
    var completion: ((PhotoCaptureDelegate) -> Void)?

    private(set) var images: [CapturedImage] = []
    private(set) var error: Error?

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        onShutter?()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            self.error = error
            return
        }
        if let handler = photoHandler {
            handler(photo)
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            self.error = CameraError.captureFailed
            return
        }
        var isProRAW = false
        if photo.isRawPhoto, let buffer = photo.pixelBuffer {
            isProRAW = AVCapturePhotoOutput.isAppleProRAWPixelFormat(CVPixelBufferGetPixelFormatType(buffer))
        }
        images.append(CapturedImage(data: data, isRAW: photo.isRawPhoto, isProRAW: isProRAW, metadata: photo.metadata))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { self.error = error }
        completion?(self)
    }
}
