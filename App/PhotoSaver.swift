//
//  PhotoSaver.swift
//  GIFWidget
//
//  Saving to Photos, and the iPhone Duo wallpaper renders.
//
//  iPhone Duo uses ONE wallpaper for both screens: the unfolded inner screen
//  (landscape, 2670x1878) shows all of it, the folded outer screen (portrait,
//  1398x2034) shows a centre crop.
//

import CoreImage
import Photos
import UIKit

enum DuoScreen {
    /// Inner screen, unfolded (landscape).
    static let inner = CGSize(width: 2670, height: 1878)
    /// Outer screen, folded (portrait).
    static let outer = CGSize(width: 1398, height: 2034)

    static var innerAspect: CGFloat { inner.width / inner.height }
    static var outerAspect: CGFloat { outer.width / outer.height }
}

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

    static func ensureAddAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.notAllowed }
    }

    /// Saves `image` and returns its pixel size as written.
    @discardableResult
    static func saveImage(_ image: UIImage) async throws -> CGSize {
        try await ensureAddAccess()
        guard let data = image.jpegData(compressionQuality: 0.92), let cg = image.cgImage else { throw SaveError.encodeFailed }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
        return CGSize(width: cg.width, height: cg.height)
    }

    /// Saves a plain video (for converting in another app such as intoLive).
    static func saveVideo(_ url: URL) async throws {
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    /// Saves a still + MOV pair (matching content identifier) as one Live Photo.
    /// Returns the new asset's local identifier.
    static func saveLivePhoto(photo: URL, video: URL) async throws -> String? {
        try await ensureAddAccess()
        let identifier = IdentifierBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: photo, options: nil)
            request.addResource(with: .pairedVideo, fileURL: video, options: nil)
            identifier.value = request.placeholderForCreatedAsset?.localIdentifier
        }
        return identifier.value
    }

    /// Reads the saved asset back and reports whether Photos treats it as a Live Photo.
    /// Needs read access; with "limited" access an app can still see what it created.
    static func verifyLivePhoto(localIdentifier: String?) async -> String {
        guard let localIdentifier else { return "? could not check (no asset id)" }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited else {
            return "? could not check (allow Photos read access to self-check)"
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else {
            return "? saved asset not found"
        }
        let live = asset.mediaSubtypes.contains(.photoLive)
        return (live ? "Saved as Live Photo ✓" : "✗ Photos did not mark it Live (subtypes \(asset.mediaSubtypes.rawValue))")
            + " \(asset.pixelWidth)x\(asset.pixelHeight)"
    }

    /// Asks Photos to load the pair before saving: it only succeeds for a valid Live Photo pair.
    static func preflightLivePhoto(photo: URL, video: URL, size: CGSize) async -> Bool {
        await withCheckedContinuation { continuation in
            let gate = ResumeOnce()
            PHLivePhoto.request(
                withResourceFileURLs: [photo, video],
                placeholderImage: nil,
                targetSize: size,
                contentMode: .aspectFit
            ) { livePhoto, info in
                if (info[PHLivePhotoInfoIsDegradedKey] as? Bool) == true, info[PHLivePhotoInfoErrorKey] == nil { return }
                guard gate.claim() else { return }
                continuation.resume(returning: livePhoto != nil && info[PHLivePhotoInfoErrorKey] == nil)
            }
        }
    }

    // MARK: Renders

    /// Centre-crops `image` to the aspect of `size`, then scales it to exactly `size` pixels.
    static func centerCrop(_ image: UIImage, to size: CGSize) -> UIImage {
        render(size: size) { _ in
            image.draw(in: fillRect(for: image.size, in: size))
        }
    }

    /// One wallpaper for both Duo screens (2670x1878). Wide art is centre-cropped.
    /// Portrait art is placed whole in the middle, over a blurred, darkened fill of itself,
    /// so the folded outer screen still shows the art and unfolding reveals the extension.
    static func duoWallpaper(_ image: UIImage) -> UIImage {
        let size = DuoScreen.inner
        let aspect = image.size.width / max(image.size.height, 1)
        if aspect >= DuoScreen.innerAspect * 0.85 {
            return centerCrop(image, to: size)
        }
        let background = blurred(image, radius: 40)
        return render(size: size) { context in
            if let background {
                background.draw(in: fillRect(for: background.size, in: size))
            }
            UIColor.black.withAlphaComponent(0.25).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let height = size.height
            let width = height * aspect
            image.draw(in: CGRect(x: (size.width - width) / 2, y: 0, width: width, height: height))
        }
    }

    private static func fillRect(for source: CGSize, in size: CGSize) -> CGRect {
        let scale = max(size.width / source.width, size.height / source.height)
        let drawn = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(origin: CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2), size: drawn)
    }

    private static func render(size: CGSize, _ draw: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image(actions: draw)
    }

    private static func blurred(_ image: UIImage, radius: Double) -> UIImage? {
        // Blur a small copy: cheaper, and the blur hides the low resolution.
        let small = centerCrop(image, to: CGSize(width: 534, height: 376))
        guard let input = small.cgImage.map(CIImage.init(cgImage:)) else { return nil }
        let output = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius / 5])
            .cropped(to: input.extent)
        guard let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Carries the created asset's id out of the Photos change block.
private final class IdentifierBox: @unchecked Sendable {
    var value: String?
}

/// Lets a callback that may fire several times resume a continuation once.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
