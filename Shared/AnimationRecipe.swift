//
//  AnimationRecipe.swift
//  Shared by the app and the widget extension.
//
//  A wallpaper animation described by its inputs instead of its frames, so the
//  widget can re-create it without any file sharing with the app (free-account
//  signing drops the App Group). The app shows a short code; the user pastes it
//  into the widget's "Animation code" field. The widget downloads the catalog
//  wallpaper, rebuilds the crop (from the original image or the square Duo
//  master), renders the effect itself and caches the frames.
//
//  Code format: gw1:<wallpaper id>:<master o|s>:<effect>:<x>,<y>,<w>,<h>
//  (crop normalised 0...1 in the master image).
//

import Foundation
import ImageIO
import UIKit

struct AnimationRecipe: Hashable {
    enum Master: String {
        /// The wallpaper image as downloaded.
        case original = "o"
        /// The square "Save for Duo" master built from it.
        case duoSquare = "s"
    }

    var wallpaperID: String
    var master: Master
    var effect: WallpaperEffect
    var crop: CGRect

    var code: String {
        let numbers = [crop.minX, crop.minY, crop.width, crop.height].map { String(format: "%.4f", $0) }
        return "gw1:\(wallpaperID):\(master.rawValue):\(effect.rawValue):\(numbers.joined(separator: ","))"
    }

    init(wallpaperID: String, master: Master, effect: WallpaperEffect, crop: CGRect) {
        self.wallpaperID = wallpaperID
        self.master = master
        self.effect = effect
        self.crop = crop
    }

    init?(code: String) {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").map(String.init)
        guard parts.count == 5, parts[0] == "gw1",
              let master = Master(rawValue: parts[2]),
              let effect = WallpaperEffect(rawValue: parts[3])
        else { return nil }
        let numbers = parts[4].split(separator: ",").compactMap { Double($0) }
        guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { return nil }
        self.init(
            wallpaperID: parts[1], master: master, effect: effect,
            crop: CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        )
    }

    /// Stable cache key.
    var key: String {
        let hash = code.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
        return String(hash, radix: 36)
    }
}

enum RecipeRenderer {
    enum RecipeError: LocalizedError {
        case wallpaperNotInCatalog(String)
        case notPreparedYet
        case decodeFailed

        var errorDescription: String? {
            switch self {
            case .wallpaperNotInCatalog(let id): return "wallpaper \(id) is not in the catalog"
            case .notPreparedYet: return "prepares after the widget is added"
            case .decodeFailed: return "could not read the wallpaper image"
            }
        }
    }

    /// Bytes allowed for the decoded source while rendering (released before frames load).
    // Kept low: the widget extension is killed near 30 MB, which showed as a black widget.
    static let sourceBudget = 6 * 1024 * 1024

    /// Folder with the rendered frames (library item layout) and its item, rendering if needed.
    static func prepare(
        _ recipe: AnimationRecipe, widgetPixels: CGSize, allowNetwork: Bool
    ) async throws -> (LibraryItem, URL) {
        let folder = Caches.directory("recipes/\(recipe.key)-\(Int(widgetPixels.width))x\(Int(widgetPixels.height))")
        if let data = try? Data(contentsOf: folder.appendingPathComponent("info.json")),
           let item = try? JSONDecoder().decode(LibraryItem.self, from: data) {
            return (item, folder)
        }
        guard allowNetwork else { throw RecipeError.notPreparedYet }

        var catalog = CatalogClient.cached()
        if catalog?.wallpapers.contains(where: { $0.id == recipe.wallpaperID }) != true {
            catalog = await CatalogClient.fetch(timeout: 8)
        }
        guard let wallpaper = catalog?.wallpapers.first(where: { $0.id == recipe.wallpaperID }) else {
            throw RecipeError.wallpaperNotInCatalog(recipe.wallpaperID)
        }
        let file = try await Caches.download(wallpaper.imageURL, into: "recipe-sources", fallbackExtension: "jpg", timeout: 20)

        let result: EffectRenderer.Result = try autoreleasepool {
            guard let crop = cropImage(recipe, file: file, widgetPixels: widgetPixels) else { throw RecipeError.decodeFailed }
            let target = CGSize(width: min(widgetPixels.width, crop.size.width), height: min(widgetPixels.height, crop.size.height))
            return EffectRenderer.render(crop: crop, effect: recipe.effect, target: target, preview: false, memoryBudget: 6 * 1024 * 1024)
        }

        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try EffectRenderer.write(result, to: folder)
        let item = LibraryItem(
            id: recipe.key, title: "\(wallpaper.title) \(recipe.effect.label)",
            kind: result.isOverlay ? .overlay : .frames,
            frameDuration: EffectRenderer.frameDuration(of: result), created: Date()
        )
        try JSONEncoder().encode(item).write(to: folder.appendingPathComponent("info.json"), options: .atomic)
        return (item, folder)
    }

    /// Decodes just enough of the wallpaper for the crop to cover the widget, builds the
    /// master if needed, and returns a copy of the crop (so the big image can be freed).
    private static func cropImage(_ recipe: AnimationRecipe, file: URL, widgetPixels: CGSize) -> UIImage? {
        guard
            let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let original = CGSize(width: width, height: height)
        let maxSide = (Double(sourceBudget) / 4).squareRoot() // largest square that fits the budget

        let masterImage: UIImage
        switch recipe.master {
        case .original:
            // Scale so the crop covers the widget, within budget, never above the source.
            let needed = max(widgetPixels.width / (recipe.crop.width * original.width),
                             widgetPixels.height / (recipe.crop.height * original.height))
            let budgetScale = (Double(sourceBudget) / 4 / (original.width * original.height)).squareRoot()
            let scale = min(1, needed, budgetScale)
            guard let image = thumbnail(source, maxPixel: max(original.width, original.height) * scale) else { return nil }
            masterImage = image
        case .duoSquare:
            let needed = max(widgetPixels.width / recipe.crop.width, widgetPixels.height / recipe.crop.height)
            let side = min(DuoScreen.squareSide, needed, maxSide).rounded()
            // The art is drawn to fit the square, so its long side equals `side`.
            guard let art = thumbnail(source, maxPixel: side) else { return nil }
            masterImage = DuoMaster.square(art, side: side)
        }

        let m = masterImage.size
        let rect = CGRect(
            x: recipe.crop.minX * m.width, y: recipe.crop.minY * m.height,
            width: recipe.crop.width * m.width, height: recipe.crop.height * m.height
        ).integral
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        return DuoMaster.render(size: rect.size) { _ in
            masterImage.draw(at: CGPoint(x: -rect.minX, y: -rect.minY))
        }
    }

    private static func thumbnail(_ source: CGImageSource, maxPixel: CGFloat) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel.rounded()),
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
}
