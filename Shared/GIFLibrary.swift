//
//  GIFLibrary.swift
//  Shared by the app and the widget extension.
//
//  GIFs are bundled at build time from the repo's `gifs/` folder, which is
//  copied into each target as a folder resource named `gifs`.
//

import Foundation
import ImageIO
import UIKit

struct GIFItem: Identifiable, Hashable {
    /// File name without extension, e.g. "plasma".
    let id: String
    let url: URL

    var displayName: String { GIFLibrary.displayName(for: id) }
}

enum GIFLibrary {
    /// "my_cat-loop" -> "My Cat Loop"
    static func displayName(for id: String) -> String {
        id.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    /// The bundled `gifs` folder of the running bundle (the .appex inside the widget).
    static var directory: URL? { Bundle.main.url(forResource: "gifs", withExtension: nil) }

    static var all: [GIFItem] {
        guard let dir = directory else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        )) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "gif" }
            .map { GIFItem(id: $0.deletingPathExtension().lastPathComponent, url: $0) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    static func item(id: String?) -> GIFItem? {
        let items = all
        if let id, let match = items.first(where: { $0.id == id }) { return match }
        return items.first
    }
}

/// A GIF decoded into a bounded set of frames.
struct DecodedGIF {
    let frames: [UIImage]
    /// Seconds each frame stays on screen, same count as `frames`.
    let durations: [Double]
    /// Frames in the source file, before any were dropped to fit `maxFrames`.
    var sourceFrameCount: Int = 0
    /// Frames ImageIO could not decode (skipped).
    var failedFrames: Int = 0

    var pixelSize: CGSize {
        guard let image = frames.first?.cgImage else { return .zero }
        return CGSize(width: image.width, height: image.height)
    }

    var bitmapBytes: Int {
        frames.reduce(0) { total, frame in
            total + (frame.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        }
    }

    var totalDuration: Double { durations.reduce(0, +) }
}

enum GIFDecodeError: LocalizedError {
    case cannotOpen(String)
    case noFrames(String)
    case allFramesFailed(String, Int)

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let name): return "ImageIO could not open \(name)"
        case .noFrames(let name): return "\(name) has 0 frames"
        case .allFramesFailed(let name, let count): return "all \(count) frames of \(name) failed to decode"
        }
    }
}

enum GIFDecoder {
    /// Decodes `url`, keeping at most `maxFrames` frames and downsampling so the
    /// decoded bitmaps stay within `memoryBudget` bytes (RGBA, 4 bytes/pixel).
    /// Widget extensions are killed at roughly 30 MB, so the widget passes a
    /// conservative budget. Dropped frames donate their delay to the kept frame,
    /// so the loop keeps its original length.
    /// Decodes for a widget of `widgetPixels`: frames sized to cover it (see `FramePlan`),
    /// trading frame count for resolution to stay within `memoryBudget`.
    /// `targetFPS`: keep at least this frame rate (lowering resolution to fit); nil keeps
    /// resolution first (at least `FramePlan.minFrames` frames).
    static func decode(
        url: URL, widgetPixels: CGSize, maxFrames: Int, memoryBudget: Int, targetFPS: Double? = nil
    ) throws -> (DecodedGIF, FramePlan.Plan) {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int
        else { throw GIFDecodeError.cannotOpen(url.lastPathComponent) }
        let count = CGImageSourceGetCount(source)
        let loop = (0 ..< count).reduce(0.0) { $0 + frameDelay(source: source, index: $1) }
        let plan = FramePlan.make(
            source: CGSize(width: width, height: height),
            sourceFrames: count,
            widget: widgetPixels,
            maxFrames: maxFrames,
            memoryBudget: memoryBudget,
            minFrames: FramePlan.minFrames(loopSeconds: loop, targetFPS: targetFPS)
        )
        let gif = try decode(
            url: url,
            maxFrames: plan.count,
            maxPixelSize: Int(max(plan.size.width, plan.size.height).rounded(.up)),
            memoryBudget: Int.max / 2
        )
        return (gif, plan)
    }

    static func decode(
        url: URL,
        maxFrames: Int,
        maxPixelSize: Int,
        memoryBudget: Int
    ) throws -> DecodedGIF {
        let name = url.lastPathComponent
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            throw GIFDecodeError.cannotOpen(name)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw GIFDecodeError.noFrames(name) }

        // Keep up to maxFrames frames, evenly spaced (fractional stride): an integer step
        // would keep only 12 of 24 frames when 22 are wanted, halving the frame rate.
        let keptCount = min(count, max(1, maxFrames))
        let picks: [Int] = (0 ..< keptCount).map { Int((Double($0) * Double(count) / Double(keptCount)).rounded(.down)) }

        // Largest square edge that keeps every kept frame inside the budget.
        let budgetEdge = Int((Double(memoryBudget) / Double(4 * keptCount)).squareRoot())
        let pixelSize = max(64, min(maxPixelSize, budgetEdge))

        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ] as CFDictionary

        var frames: [UIImage] = []
        var durations: [Double] = []
        frames.reserveCapacity(keptCount)
        durations.reserveCapacity(keptCount)

        var failed = 0
        for (k, index) in picks.enumerated() {
            // Each kept frame lasts until the next kept one, so the loop keeps its length.
            let next = k + 1 < picks.count ? picks[k + 1] : count
            var duration = 0.0
            for j in index ..< next { duration += frameDelay(source: source, index: j) }
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, thumbOptions) else {
                failed += 1
                if let last = durations.indices.last { durations[last] += duration }
                continue
            }
            frames.append(UIImage(cgImage: cgImage))
            durations.append(duration)
        }

        guard !frames.isEmpty else { throw GIFDecodeError.allFramesFailed(name, keptCount) }
        return DecodedGIF(frames: frames, durations: durations, sourceFrameCount: count, failedFrames: failed)
    }

    /// Delay for one frame, matching browser behaviour: delays under 20 ms play at 100 ms.
    static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else { return 0.1 }
        let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
            ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }
}

/// Chooses frame size and count for a widget.
///
/// - Size: just enough to aspect-fill the widget at its real pixel size, never
///   larger than the source. WidgetKit refuses to archive an image whose area is
///   more than about 1.44x the widget's pixel area (the widget then renders
///   blank), so each frame is capped at 1.2x that area.
/// - Count: as many frames as fit in the memory budget (decoded RGBA), at least
///   `minFrames` (resolution drops further if even that does not fit).
enum FramePlan {
    struct Plan {
        var size: CGSize
        var count: Int
        var widget: CGSize

        var summary: String {
            "\(count) frames at \(Int(size.width))x\(Int(size.height)) for widget \(Int(widget.width))x\(Int(widget.height)) px"
        }
    }

    static let minFrames = 8
    static let maxAreaFactor: CGFloat = 1.2

    /// Screen scale for widget points (3 on current iPhones).
    static var screenScale: CGFloat {
        let scale = UIScreen.main.scale
        return scale >= 1 ? scale : 3
    }

    static func widgetPixels(points: CGSize) -> CGSize {
        let size = points.width > 0 && points.height > 0 ? points : CGSize(width: 170, height: 170)
        return CGSize(width: size.width * screenScale, height: size.height * screenScale)
    }

    /// Frames needed to play `loopSeconds` at `targetFPS` (nil: resolution first, `minFrames`).
    static func minFrames(loopSeconds: Double, targetFPS: Double?) -> Int {
        guard let targetFPS, loopSeconds > 0 else { return minFrames }
        return max(minFrames, Int((loopSeconds * targetFPS).rounded(.up)))
    }

    static func make(
        source: CGSize, sourceFrames: Int, widget: CGSize, maxFrames: Int, memoryBudget: Int,
        minFrames wanted: Int = FramePlan.minFrames
    ) -> Plan {
        guard source.width > 0, source.height > 0 else { return Plan(size: source, count: 1, widget: widget) }
        var scale = min(1, max(widget.width / source.width, widget.height / source.height))
        let maxArea = maxAreaFactor * widget.width * widget.height
        let area = source.width * source.height * scale * scale
        if area > maxArea { scale *= (maxArea / area).squareRoot() }
        var size = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())

        let available = max(1, min(sourceFrames, maxFrames))
        let frameBytes = max(1, size.width * size.height * 4)
        var count = min(available, Int(Double(memoryBudget) / Double(frameBytes)))
        let floor = min(wanted, available)
        if count < floor {
            count = floor
            let shrink = (Double(memoryBudget) / (Double(count) * Double(frameBytes))).squareRoot()
            size = CGSize(width: (size.width * shrink).rounded(.down), height: (size.height * shrink).rounded(.down))
        }
        return Plan(size: size, count: max(1, count), widget: widget)
    }
}
