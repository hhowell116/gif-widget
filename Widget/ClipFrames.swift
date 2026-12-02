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
    static let maxFrames = 30 // 2.5 s at 12 fps

    struct Result {
        var gif: DecodedGIF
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

    /// Frames for `clip`, at most `memoryBudget` bytes of bitmaps in total.
    static func load(clip: Catalog.VideoItem, memoryBudget: Int, allowDownload: Bool = true) async throws -> Result {
        let maxPixels = Double(memoryBudget) / 4 / Double(maxFrames)
        let dir = Caches.directory("clips/\(clip.id)-\(Int(maxPixels))")

        let cached = frameFiles(in: dir)
        if !cached.isEmpty {
            return Result(gif: gif(from: cached), cacheHit: true, downloadMs: 0)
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
        let aspect = abs(oriented.width) / max(abs(oriented.height), 1)
        let duration = try await asset.load(.duration).seconds

        // Largest box with the video's aspect that fits the per-frame pixel budget.
        let height = (maxPixels / Double(aspect)).squareRoot()
        let box = CGSize(width: (height * Double(aspect)).rounded(), height: height.rounded())

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = box
        let tolerance = CMTime(value: 1, timescale: 48)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let count = max(1, min(maxFrames, Int((duration.isFinite ? duration : 0) * fps)))
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0 ..< count {
            let time = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image,
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
            else { continue }
            try data.write(to: dir.appendingPathComponent(String(format: "%03d.jpg", i)))
        }

        let files = frameFiles(in: dir)
        guard !files.isEmpty else { throw ClipError.noFrames }
        return Result(gif: gif(from: files), cacheHit: false, downloadMs: downloadMs)
    }

    private static func frameFiles(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func gif(from files: [URL]) -> DecodedGIF {
        let frames = files.compactMap { UIImage(contentsOfFile: $0.path) }
        return DecodedGIF(
            frames: frames,
            durations: Array(repeating: 1 / fps, count: frames.count),
            sourceFrameCount: files.count,
            failedFrames: files.count - frames.count
        )
    }
}
