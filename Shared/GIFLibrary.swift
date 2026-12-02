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

        let step = max(1, Int((Double(count) / Double(max(1, maxFrames))).rounded(.up)))
        let keptCount = (count + step - 1) / step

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
        var index = 0
        while index < count {
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, thumbOptions) else {
                failed += 1
                index += step
                continue
            }
            var duration = 0.0
            for j in index ..< min(index + step, count) {
                duration += frameDelay(source: source, index: j)
            }
            frames.append(UIImage(cgImage: cgImage))
            durations.append(duration)
            index += step
        }

        guard !frames.isEmpty else { throw GIFDecodeError.allFramesFailed(name, keptCount) }
        return DecodedGIF(frames: frames, durations: durations, sourceFrameCount: count, failedFrames: failed)
    }

    /// Delay for one frame, matching browser behaviour: delays under 20 ms play at 100 ms.
    private static func frameDelay(source: CGImageSource, index: Int) -> Double {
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
