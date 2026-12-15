import Photos
import UniformTypeIdentifiers

/// Enregistrement dans la photothèque. Les DNG sont enregistrés tels quels :
/// Lightroom, Photos ou Darkroom les importent comme de vrais fichiers RAW.
enum PhotoLibrary {
    enum LibraryError: LocalizedError {
        case denied
        var errorDescription: String? { "Accès à la photothèque refusé. Autorisez Lumos dans Réglages › Confidentialité › Photos." }
    }

    struct Resource {
        var type: PHAssetResourceType
        var data: Data
        var uti: String
    }

    static func ensureAccess() async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            return
        case .notDetermined:
            let newStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            if newStatus != .authorized && newStatus != .limited { throw LibraryError.denied }
        default:
            throw LibraryError.denied
        }
    }

    static func save(_ resources: [Resource]) async throws {
        guard !resources.isEmpty else { return }
        try await ensureAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            for resource in resources {
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = resource.uti
                request.addResource(with: resource.type, data: resource.data, options: options)
            }
        }
    }

    static func saveImage(_ data: Data, uti: String = UTType.heic.identifier) async throws {
        try await save([Resource(type: .photo, data: data, uti: uti)])
    }

    /// DNG seul (recommandé pour Lightroom) ou DNG + HEIF couplés dans la même photo.
    static func saveRAW(dng: Data, processed: Data? = nil) async throws {
        let dngType = "com.adobe.raw-image"
        if let processed {
            try await save([
                Resource(type: .photo, data: processed, uti: UTType.heic.identifier),
                Resource(type: .alternatePhoto, data: dng, uti: dngType),
            ])
        } else {
            try await save([Resource(type: .photo, data: dng, uti: dngType)])
        }
    }
}
