//
//  ClipFrames.swift
//  GIFWidgetExtension
//
//  Turns a catalog clip (MP4 link) into widget frames inside the extension:
//  download -> AVAssetImageGenerator -> JPEG frames in the extension's own
//  caches dir. Later timelines load the cached JPEGs. No App Group needed.
//

import AVFoundation
import UIKit

enum ClipFrames {
    static let fps = 12.0
    static let maxFrames = 72
    static let loopSeconds = 3.0

    struct Result {
        var gif: DecodedGIF
        var plan: FramePlan.Plan
        var cacheHit: Bool
        var downloadMs: Int
    }

    enum ClipError: LocalizedError {
        case noVideoURL(String)
        case noVideoTrack
        case noFrames
        case notDownloadedYet

        var errorDescription: String? {
            switch self {
            case .noVideoURL(let id): return "clip \(id) has no video URL in the catalog"
            case .noVideoTrack: return "downloaded file has no video track"
            case .noFrames: return "could not extract any frames"
            case .notDownloadedYet: return "downloads after the widget is added"
            }
        }
    }

    /// Frames for `clip`, sized for a widget of `widgetPixels` (see `FramePlan`) and
    /// within `memoryBudget` bytes of decoded bitmaps. Uses the small preview MP4 (fast
    /// to download inside the widget); frames are never larger than that source.
    static func load(
        clip: Catalog.VideoItem,
        widgetPixels: CGSize,
        memoryBudget: Int,
        quality: WidgetQuality = .balanced,
        allowDownload: Bool = true
    ) async throws -> Result {
        let fps = quality.clipFPS
        let dir = Caches.directory("clips/\(clip.id)-\(Int(widgetPixels.width))x\(Int(widgetPixels.height))-\(quality.rawValue)")

        let cached = frameFiles(in: dir)
        if !cached.isEmpty {
            let gif = gif(from: cached)
            let plan = FramePlan.Plan(size: gif.pixelSize, count: gif.frames.count, widget: widgetPixels)
            return Result(gif: gif, plan: plan, cacheHit: true, downloadMs: 0)
        }

        guard allowDownload else { throw ClipError.notDownloadedYet }
        guard let url = clip.previewURL ?? clip.videoURL else { throw ClipError.noVideoURL(clip.id) }
        let start = Date()
        let file = try await Caches.download(url, into: "clip-downloads", fallbackExtension: "mp4", timeout: 25)
        let downloadMs = Int(Date().timeIntervalSince(start) * 1000)
        defer { try? FileManager.default.removeItem(at: file) }

        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ClipError.noVideoTrack }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let oriented = natural.applying(transform)
        let source = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let duration = try await asset.load(.duration).seconds
        // Up to `loopSeconds` of the clip at a steady `fps`.
        let seconds = min(loopSeconds, duration.isFinite ? duration : 0)
        let available = max(1, min(maxFrames, Int(seconds * fps)))

        let plan = FramePlan.make(
            source: source, sourceFrames: available, widget: widgetPixels,
            maxFrames: maxFrames, memoryBudget: memoryBudget,
            minFrames: quality.targetFPS == nil ? FramePlan.minFrames : available
        )

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = plan.size
        let tolerance = CMTime(value: 1, timescale: 48)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        // Steady frame rate: if fewer frames fit (Sharp), the loop gets shorter
        // instead of the frames being spread out (which looked choppy).
        let interval = 1 / fps
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0 ..< plan.count {
            let time = CMTime(seconds: Double(i) * interval, preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image,
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.9)
            else { continue }
            try data.write(to: dir.appendingPathComponent(String(format: "%03d.jpg", i)))
        }
        try? Data(String(interval).utf8).write(to: dir.appendingPathComponent("interval.txt"))

        let files = frameFiles(in: dir)
        guard !files.isEmpty else { throw ClipError.noFrames }
        return Result(gif: gif(from: files), plan: plan, cacheHit: false, downloadMs: downloadMs)
    }

    private static func frameFiles(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func gif(from files: [URL]) -> DecodedGIF {
        let frames = files.compactMap { UIImage(contentsOfFile: $0.path) }
        let intervalFile = files.first?.deletingLastPathComponent().appendingPathComponent("interval.txt")
        let interval = intervalFile
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .flatMap(Double.init) ?? 1 / fps
        return DecodedGIF(
            frames: frames,
            durations: Array(repeating: interval, count: frames.count),
            sourceFrameCount: files.count,
            failedFrames: files.count - frames.count
        )
    }
}
