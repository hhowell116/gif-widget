//
//  SharedLibrary.swift
//  Shared by the app and the widget extension.
//
//  "My GIFs": imported GIFs/videos and wallpaper animations made in the app,
//  stored in the App Group container so the widget can read them.
//
//  Re-signers (Sideloadly with automatic bundle IDs, AltStore) may rename the
//  App Group, so the group ID is discovered at runtime: ALTAppGroups in
//  Info.plist, then the groups in the embedded provisioning profile (the app's
//  and the extension's), then the built-in default. If none is reachable the
//  app says so and the widget falls back to bundled GIFs and catalog clips.
//

import Foundation
import ImageIO
import UIKit

enum SharedContainer {
    static let defaultGroup = "group.io.github.hhowell116.gifwidget"

    struct Resolved {
        let groupID: String
        let url: URL
    }

    /// Group IDs to try, most specific first.
    static var candidates: [String] {
        var ids: [String] = []
        if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { ids += alt }
        for bundleURL in [Bundle.main.bundleURL, containingAppURL].compactMap({ $0 }) {
            ids += provisionedGroups(in: bundleURL)
        }
        ids.append(defaultGroup)
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    static var resolved: Resolved? {
        for id in candidates {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
                return Resolved(groupID: id, url: url)
            }
        }
        return nil
    }

    /// One line for Debug / About.
    static var statusLine: String {
        if let resolved { return "App Group OK: \(resolved.groupID)" }
        return "App Group NOT reachable (tried \(candidates.joined(separator: ", ")))"
    }

    /// From inside the widget extension, the app bundle is two levels up (App.app/PlugIns/X.appex).
    private static var containingAppURL: URL? {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "appex" else { return nil }
        return url.deletingLastPathComponent().deletingLastPathComponent()
    }

    /// App Groups in `embedded.mobileprovision` (a signed plist; the XML is readable in place).
    private static func provisionedGroups(in bundleURL: URL) -> [String] {
        guard
            let data = try? Data(contentsOf: bundleURL.appendingPathComponent("embedded.mobileprovision")),
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex),
            let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound ..< end.upperBound), format: nil
            ) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any],
            let groups = entitlements["com.apple.security.application-groups"] as? [String]
        else { return [] }
        return groups
    }
}

/// One saved item: a folder `<library>/<id>/` with `info.json` plus its media.
struct LibraryItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        /// `source.gif`, decoded per widget like the bundled GIFs.
        case gif
        /// `000.jpg`, `001.jpg`, ... full frames.
        case frames
        /// `base.jpg` (full resolution still) + `000.png`, ... transparent overlay frames.
        case overlay
    }

    var id: String
    var title: String
    var kind: Kind
    /// Seconds per frame for `.frames` / `.overlay`.
    var frameDuration: Double
    var created: Date
}

enum LibraryStore {
    static var root: URL? {
        guard let resolved = SharedContainer.resolved else { return nil }
        let url = resolved.url.appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func folder(for id: String) -> URL? {
        root?.appendingPathComponent(id, isDirectory: true)
    }

    static func all() -> [LibraryItem] {
        guard let root else { return [] }
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { try? Data(contentsOf: $0.appendingPathComponent("info.json")) }
            .compactMap { try? JSONDecoder().decode(LibraryItem.self, from: $0) }
            .sorted { $0.created > $1.created }
    }

    static func item(id: String) -> LibraryItem? {
        guard let url = folder(for: id)?.appendingPathComponent("info.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LibraryItem.self, from: data)
    }

    /// Creates the folder for a new item and returns it with its info written.
    static func create(title: String, kind: LibraryItem.Kind, frameDuration: Double) throws -> (LibraryItem, URL) {
        guard root != nil else { throw LibraryError.noAppGroup }
        let item = LibraryItem(
            id: UUID().uuidString.lowercased(), title: title, kind: kind,
            frameDuration: frameDuration, created: Date()
        )
        guard let folder = folder(for: item.id) else { throw LibraryError.noAppGroup }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(item).write(to: folder.appendingPathComponent("info.json"), options: .atomic)
        return (item, folder)
    }

    static func delete(id: String) {
        if let folder = folder(for: id) { try? FileManager.default.removeItem(at: folder) }
    }

    static func files(in folder: URL, extension ext: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == ext && $0.deletingPathExtension().lastPathComponent != "base" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// First frame (or base) for thumbnails.
    static func thumbnail(for item: LibraryItem, maxPixel: Int = 240) -> UIImage? {
        guard let folder = folder(for: item.id) else { return nil }
        let url: URL?
        switch item.kind {
        case .gif: url = folder.appendingPathComponent("source.gif")
        case .frames: url = files(in: folder, extension: "jpg").first
        case .overlay: url = folder.appendingPathComponent("base.jpg")
        }
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map(UIImage.init(cgImage:))
    }

    enum LibraryError: LocalizedError {
        case noAppGroup

        var errorDescription: String? {
            "The widget can't share files with the app (App Group not available after signing). "
                + "Install the standard GIFWidget.ipa with Sideloadly so the App Group is kept."
        }
    }
}

/// Loads a library item for a widget, within the same sizing and memory rules as GIFs.
enum LibraryLoader {
    struct Loaded {
        var gif: DecodedGIF
        /// Full-resolution still under transparent overlay frames.
        var base: UIImage?
        var plan: FramePlan.Plan
    }

    static func load(
        _ item: LibraryItem, widgetPixels: CGSize, maxFrames: Int, memoryBudget: Int, targetFPS: Double? = nil,
        folder override: URL? = nil
    ) throws -> Loaded {
        guard let root = override ?? LibraryStore.folder(for: item.id) else { throw LibraryStore.LibraryError.noAppGroup }
        let folder = LibraryLoader.variant(in: root, widgetPixels: widgetPixels)
        switch item.kind {
        case .gif:
            let (gif, plan) = try GIFDecoder.decode(
                url: folder.appendingPathComponent("source.gif"),
                widgetPixels: widgetPixels, maxFrames: maxFrames, memoryBudget: memoryBudget, targetFPS: targetFPS
            )
            return Loaded(gif: gif, base: nil, plan: plan)

        case .frames:
            let files = LibraryStore.files(in: folder, extension: "jpg")
            let (frames, plan) = try loadFrames(
                files, widgetPixels: widgetPixels, maxFrames: maxFrames, budget: memoryBudget,
                minFrames: FramePlan.minFrames(loopSeconds: Double(files.count) * item.frameDuration, targetFPS: targetFPS)
            )
            let step = Double(files.count) / Double(max(frames.count, 1))
            let gif = DecodedGIF(
                frames: frames,
                durations: Array(repeating: item.frameDuration * step, count: frames.count),
                sourceFrameCount: files.count
            )
            return Loaded(gif: gif, base: nil, plan: plan)

        case .overlay:
            let baseURL = folder.appendingPathComponent("base.jpg")
            let base = try thumbnail(baseURL, maxPixel: maxPixel(for: baseURL, widget: widgetPixels))
            let baseBytes = (base.cgImage.map { $0.bytesPerRow * $0.height }) ?? 0
            let files = LibraryStore.files(in: folder, extension: "png")
            let (frames, plan) = try loadFrames(
                files, widgetPixels: widgetPixels, maxFrames: maxFrames,
                budget: max(memoryBudget - baseBytes, memoryBudget / 3),
                minFrames: FramePlan.minFrames(loopSeconds: Double(files.count) * item.frameDuration, targetFPS: targetFPS)
            )
            let step = Double(files.count) / Double(max(frames.count, 1))
            let gif = DecodedGIF(
                frames: frames,
                durations: Array(repeating: item.frameDuration * step, count: frames.count),
                sourceFrameCount: files.count
            )
            return Loaded(gif: gif, base: base, plan: plan)
        }
    }

    /// Evenly spaced subset of `files`, decoded at the planned size.
    private static func loadFrames(
        _ files: [URL], widgetPixels: CGSize, maxFrames: Int, budget: Int, minFrames: Int
    ) throws -> ([UIImage], FramePlan.Plan) {
        guard let first = files.first, let size = pixelSize(first) else { throw GIFDecodeError.noFrames("library item") }
        let plan = FramePlan.make(
            source: size, sourceFrames: files.count, widget: widgetPixels,
            maxFrames: maxFrames, memoryBudget: budget, minFrames: minFrames
        )
        let step = Double(files.count) / Double(plan.count)
        let maxPixel = Int(max(plan.size.width, plan.size.height).rounded(.up))
        var frames: [UIImage] = []
        for i in 0 ..< plan.count {
            let index = min(files.count - 1, Int(Double(i) * step))
            if let image = try? thumbnail(files[index], maxPixel: maxPixel) { frames.append(image) }
        }
        guard !frames.isEmpty else { throw GIFDecodeError.noFrames("library item") }
        return (frames, plan)
    }

    private static func maxPixel(for url: URL, widget: CGSize) -> Int {
        guard let size = pixelSize(url) else { return 1024 }
        let plan = FramePlan.make(source: size, sourceFrames: 1, widget: widget, maxFrames: 1, memoryBudget: Int.max / 2)
        return Int(max(plan.size.width, plan.size.height).rounded(.up))
    }

    private static func pixelSize(_ url: URL) -> CGSize? {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Int,
            let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return CGSize(width: w, height: h)
    }

    private static func thumbnail(_ url: URL, maxPixel: Int) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw GIFDecodeError.cannotOpen(url.lastPathComponent)
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw GIFDecodeError.cannotOpen(url.lastPathComponent)
        }
        return UIImage(cgImage: image)
    }
}

extension LibraryLoader {
    /// Items made from calibrated screenshots can hold one variant per screen/orientation
    /// (`variant-<w>x<h>`, the widget's pixel size there). Picks the variant whose shape
    /// and size best match this widget; falls back to the item folder itself.
    static func variant(in folder: URL, widgetPixels: CGSize) -> URL {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let variants: [(url: URL, size: CGSize)] = entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("variant-") else { return nil }
            let parts = name.dropFirst("variant-".count).split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2 else { return nil }
            return (url, CGSize(width: parts[0], height: parts[1]))
        }
        guard !variants.isEmpty, widgetPixels.width > 0, widgetPixels.height > 0 else { return folder }
        let aspect = widgetPixels.width / widgetPixels.height
        return variants.min { a, b in
            score(a.size, aspect: aspect, pixels: widgetPixels) < score(b.size, aspect: aspect, pixels: widgetPixels)
        }!.url
    }

    private static func score(_ size: CGSize, aspect: CGFloat, pixels: CGSize) -> Double {
        let aspectDiff = abs(log(Double(size.width / size.height) / Double(aspect)))
        let sizeDiff = abs(log(Double(size.width) / Double(pixels.width)))
        return aspectDiff * 4 + sizeDiff
    }
}
