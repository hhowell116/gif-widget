//
//  VideoPrefix.swift
//  GIFWidget
//
//  Live Photos and loops only use the first few seconds of a video, but the wide
//  catalog sources are 17-87 MB. motionbgs files keep their index (moov) at the start
//  (plain or fragmented MP4), so the opening seconds are readable from a prefix of the
//  file: download just that part with an HTTP Range request. Falls back to the whole
//  file if the server or the file does not allow it.
//

import AVFoundation
import Foundation

enum VideoPrefix {
    enum PrefixError: Error { case unsupported }

    /// A local file that holds at least the first `seconds` of `url`.
    /// `full` is true when it is the complete file.
    static func download(_ url: URL, seconds: Double, timeout: TimeInterval = 300) async throws -> (file: URL, full: Bool) {
        let folder = "live-downloads"
        let fullFile = Caches.directory(folder).appendingPathComponent(Caches.fileName(for: url, fallbackExtension: "mp4"))
        if FileManager.default.fileExists(atPath: fullFile.path) { return (fullFile, true) }

        let base = (Caches.fileName(for: url, fallbackExtension: "mp4") as NSString).deletingPathExtension
        let prefixFile = Caches.directory(folder).appendingPathComponent("\(base)-prefix\(Int(seconds.rounded(.up))).mp4")
        if FileManager.default.fileExists(atPath: prefixFile.path) { return (prefixFile, false) }

        do {
            try await fetchPrefix(url, seconds: seconds, to: prefixFile, timeout: timeout)
            return (prefixFile, false)
        } catch {
            Breadcrumbs.log("prefix download not possible (\(error)); downloading the whole file")
            return (try await Caches.download(url, into: folder, fallbackExtension: "mp4", timeout: timeout), true)
        }
    }

    /// The whole file (after a prefix turned out too short).
    static func downloadFull(_ url: URL, timeout: TimeInterval = 300) async throws -> URL {
        try await Caches.download(url, into: "live-downloads", fallbackExtension: "mp4", timeout: timeout)
    }

    private static func fetchPrefix(_ url: URL, seconds: Double, to file: URL, timeout: TimeInterval) async throws {
        // 1. The first megabyte: total size, and the index for the duration.
        let probeSize = 1_048_576
        let (probe, total) = try await range(url, upTo: probeSize, timeout: 30)
        guard total > probeSize * 4 else { throw PrefixError.unsupported }
        let probeFile = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        try probe.write(to: probeFile)
        defer { try? FileManager.default.removeItem(at: probeFile) }
        let duration = (try? await AVURLAsset(url: probeFile).load(.duration).seconds) ?? 0
        guard duration.isFinite, duration > seconds + 1 else { throw PrefixError.unsupported }

        // 2. Enough bytes for the needed seconds (+1 s and 20 % margin for bitrate swings).
        let fraction = min(1, (seconds + 1) / duration)
        let bytes = Int(Double(total) * fraction * 1.2) + probeSize
        guard bytes < Int(Double(total) * 0.85) else { throw PrefixError.unsupported }
        let (data, _) = try await range(url, upTo: bytes, timeout: timeout)
        try data.write(to: file, options: .atomic)
        Breadcrumbs.log("prefix download: \(data.count / 1_048_576) of \(total / 1_048_576) MB for \(String(format: "%.1f", seconds)) s of \(String(format: "%.0f", duration)) s")
    }

    /// GET with `Range: bytes=0-(upTo-1)`; returns the data and the total file size.
    private static func range(_ url: URL, upTo: Int, timeout: TimeInterval) async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("bytes=0-\(upTo - 1)", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (iPhone; GIFWidget)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206,
              let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
              let total = contentRange.split(separator: "/").last.flatMap({ Int($0) })
        else { throw PrefixError.unsupported }
        return (data, total)
    }
}
