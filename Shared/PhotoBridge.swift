//
//  PhotoBridge.swift
//  Shared by the app and the widget extension.
//
//  Fallback for My GIFs when there is no App Group: the app saves GIFs into a
//  "GIF Widget" album in Photos and the widget reads them with PhotoKit. Whether a
//  widget extension may read the library with the app's permission is not
//  documented; Debug shows the authorisation the widget sees.
//

import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

enum PhotoBridge {
    static let albumName = "GIF Widget"

    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    static var canRead: Bool { status == .authorized || status == .limited }

    static var statusLine: String {
        let name: String
        switch status {
        case .authorized: name = "full"
        case .limited: name = "limited"
        case .denied: name = "denied"
        case .restricted: name = "restricted"
        case .notDetermined: name = "not asked"
        @unknown default: name = "unknown"
        }
        return "Photos access: \(name), album items: \(canRead ? String(assets().count) : "n/a")"
    }

    private static func album() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }

    /// GIFs in the album, newest first.
    static func assets() -> [PHAsset] {
        guard canRead, let album = album() else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: album, options: options)
        var list: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in list.append(asset) }
        return list
    }

    static func title(of asset: PHAsset) -> String {
        let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "GIF"
        return (name as NSString).deletingPathExtension
    }

    /// Original data (the GIF bytes) of an asset, synchronously (widget timeline).
    static func data(localIdentifier: String) -> Data? {
        guard canRead,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject
        else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = true
        options.version = .original
        options.deliveryMode = .highQualityFormat
        var result: Data?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            result = data
        }
        return result
    }

    // MARK: App side

    enum BridgeError: LocalizedError {
        case notAllowed

        var errorDescription: String? { "Photos access is needed to share GIFs with the widget. Allow it in Settings > GIF Widget > Photos." }
    }

    /// Saves GIF data into the album (creating it if needed).
    static func saveGIF(_ data: Data, title: String) async throws {
        var current = status
        if current == .notDetermined { current = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard current == .authorized || current == .limited else { throw BridgeError.notAllowed }
        let existing = album()
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = title.replacingOccurrences(of: "/", with: "-") + ".gif"
            options.uniformTypeIdentifier = UTType.gif.identifier
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: options)
            guard let placeholder = request.placeholderForCreatedAsset else { return }
            let albumRequest = existing.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }

    /// Encodes frames as an animated GIF (256 colours per frame).
    static func gifData(frames: [UIImage], frameDuration: Double, maxPixel: CGFloat = 720) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil) else { return nil }
        CGImageDestinationSetProperties(dest, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        for frame in frames {
            let size = frame.size
            let scale = min(1, maxPixel / max(size.width, size.height))
            let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            let scaled = DuoMaster.render(size: target) { _ in frame.draw(in: CGRect(origin: .zero, size: target)) }
            guard let cg = scaled.cgImage else { continue }
            CGImageDestinationAddImage(dest, cg, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frameDuration],
            ] as CFDictionary)
        }
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

extension PhotoBridge {
    /// Deletes album assets from the library (iOS asks the user to confirm).
    static func delete(localIdentifiers: [String]) async throws {
        guard !localIdentifiers.isEmpty else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
        guard assets.count > 0 else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }
}
