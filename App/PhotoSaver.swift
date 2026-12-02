//
//  PhotoSaver.swift
//  GIFWidget
//
//  Add-only Photos access (NSPhotoLibraryAddUsageDescription).
//

import Photos
import UIKit

enum PhotoSaver {
    enum SaveError: LocalizedError {
        case notAllowed
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .notAllowed: return "Photos access was denied. Allow it in Settings > GIF Widget > Photos."
            case .encodeFailed: return "Could not encode the image."
            }
        }
    }

    static func ensureAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.notAllowed }
    }

    static func saveImage(_ image: UIImage) async throws {
        try await ensureAccess()
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw SaveError.encodeFailed }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }

    /// Saves a plain video (for converting in another app such as intoLive).
    static func saveVideo(_ url: URL) async throws {
        try await ensureAccess()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    /// Saves a still + MOV pair (matching content identifier) as one Live Photo.
    static func saveLivePhoto(photo: URL, video: URL) async throws {
        try await ensureAccess()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: photo, options: nil)
            request.addResource(with: .pairedVideo, fileURL: video, options: nil)
        }
    }

    /// Centre-crops `image` to the aspect of `size`, then scales it to exactly `size` pixels.
    static func centerCrop(_ image: UIImage, to size: CGSize) -> UIImage {
        let source = image.size
        let scale = max(size.width / source.width, size.height / source.height)
        let drawn = CGSize(width: source.width * scale, height: source.height * scale)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
    }
}
