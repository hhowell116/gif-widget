//
//  LockScreenLoop.swift
//  GIFWidget
//
//  "Loop on Lock Screen": a looping animation on the Lock Screen through the
//  public Now Playing animated artwork API (iOS 26+, MPMediaItemAnimatedArtwork).
//  The app plays silent audio so it is the Now Playing app, and publishes a
//  3:4 H.264 loop as the full-screen (3x4) animated artwork. iOS shows the still
//  preview instead under Low Power Mode, Low Data Mode, thermal pressure,
//  Reduce Motion, or with "Auto-Play Animated Images" off.
//
//  Reference: MetrolistGroup/Metrolist PR #5198 (publishes the 1x1 and 3x4 keys).
//

import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - Making the loop

enum LoopMaker {
    struct Loop {
        let video: URL
        let preview: UIImage
        let size: CGSize
        let seconds: Double
    }

    enum LoopError: LocalizedError {
        case noVideoTrack
        case tooShort
        case exportFailed(String)
        case previewFailed

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "The video has no video track."
            case .tooShort: return "The video is too short for a loop."
            case .exportFailed(let reason): return "Could not make the loop: \(reason)"
            case .previewFailed: return "Could not make the preview image."
            }
        }
    }

    static let standard = CGSize(width: 720, height: 960)
    static let high = CGSize(width: 1080, height: 1440)

    /// A seamless 3:4 loop: `seconds` long, the last `fade` seconds crossfade into
    /// the start. Centre-cropped to `size`, which is lowered to 720x960 if the source
    /// is too small for it (never upscales past the source crop).
    /// `maxLongSide`: export mode (WorkTweaks): any `aspect`, as large as the source allows
    /// up to that long side, instead of the 3:4 Now Playing sizes.
    static func make(
        from source: URL, size requested: CGSize, seconds: Double = 4, fade: Double = 0.6,
        aspect: CGFloat = 3.0 / 4.0, maxLongSide: CGFloat? = nil
    ) async throws -> Loop {
        let asset = AVURLAsset(url: source)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .video).first else { throw LoopError.noVideoTrack }
        let naturalSize = try await sourceTrack.load(.naturalSize)
        let transform = try await sourceTrack.load(.preferredTransform)
        let range = try await sourceTrack.load(.timeRange)

        let upright = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let source = CGSize(width: abs(upright.width), height: abs(upright.height))
        let size: CGSize
        if let maxLongSide {
            size = LivePhotoMaker.outputSize(source: source, aspect: aspect, maxLongSide: maxLongSide)
        } else {
            let cropWidth = min(source.width, source.height * 3 / 4)
            size = cropWidth >= requested.width ? requested : standard
        }

        let length = min(seconds, range.duration.seconds - fade)
        guard length >= 2 else { throw LoopError.tooShort }
        let loopDuration = CMTime(seconds: length, preferredTimescale: 600)
        let fadeDuration = CMTime(seconds: fade, preferredTimescale: 600)
        let fadeStart = loopDuration - fadeDuration

        // Track A plays source [fade, fade + length). Track B plays source [0, fade)
        // over A's last `fade` seconds, fading in, so the loop's end becomes its start.
        let composition = AVMutableComposition()
        guard
            let trackA = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let trackB = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw LoopError.noVideoTrack }
        try trackA.insertTimeRange(CMTimeRange(start: range.start + fadeDuration, duration: loopDuration), of: sourceTrack, at: .zero)
        try trackB.insertTimeRange(CMTimeRange(start: range.start, duration: fadeDuration), of: sourceTrack, at: fadeStart)

        let fill = fillTransform(preferred: transform, upright: upright, source: source, render: size)
        let layerA = AVMutableVideoCompositionLayerInstruction(assetTrack: trackA)
        layerA.setTransform(fill, at: .zero)
        let layerB = AVMutableVideoCompositionLayerInstruction(assetTrack: trackB)
        layerB.setTransform(fill, at: .zero)
        layerB.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: CMTimeRange(start: fadeStart, duration: fadeDuration))

        let main = AVMutableVideoCompositionInstruction()
        main.timeRange = CMTimeRange(start: .zero, duration: fadeStart)
        main.layerInstructions = [layerA]
        let blend = AVMutableVideoCompositionInstruction()
        blend.timeRange = CMTimeRange(start: fadeStart, duration: fadeDuration)
        blend.layerInstructions = [layerB, layerA] // first is on top

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = size
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [main, blend]

        let dir = Caches.directory("lock-loops")
        let name = UUID().uuidString
        let videoURL = dir.appendingPathComponent("\(name).mp4")
        try await export(composition, videoComposition: videoComposition, to: videoURL)

        // Preview: first frame of the loop, 3:4, at least 900x1200.
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let frame = try? await generator.image(at: .zero).image else { throw LoopError.previewFailed }
        let previewSize = size.width >= 900 ? size : CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let preview = UIGraphicsImageRenderer(size: previewSize, format: format).image { _ in
            UIImage(cgImage: frame).draw(in: CGRect(origin: .zero, size: previewSize))
        }
        return Loop(video: videoURL, preview: preview, size: size, seconds: length)
    }

    private static func fillTransform(preferred: CGAffineTransform, upright: CGRect, source: CGSize, render: CGSize) -> CGAffineTransform {
        let scale = max(render.width / source.width, render.height / source.height)
        return preferred
            .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(
                translationX: (render.width - source.width * scale) / 2,
                y: (render.height - source.height * scale) / 2
            ))
    }

    /// H.264 MP4 (AVAssetExportPresetHighestQuality writes H.264 for SDR video).
    private static func export(_ asset: AVAsset, videoComposition: AVVideoComposition, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw LoopError.exportFailed("no export session")
        }
        session.videoComposition = videoComposition
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw LoopError.exportFailed(session.error?.localizedDescription ?? "status \(session.status.rawValue)")
        }
    }
}

// MARK: - Playing it

@MainActor
final class LockScreenLooper: ObservableObject {
    static let shared = LockScreenLooper()

    @Published private(set) var title: String?
    @Published private(set) var lastResult: String?

    private var player: AVAudioPlayer?
    private var commandTargets: [Any] = []

    var isLooping: Bool { title != nil }

    /// Keys this iOS version accepts for animated artwork (empty before iOS 26).
    var supportedKeys: [String] {
        if #available(iOS 26.0, *) {
            return MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        }
        return []
    }

    /// For the Diagnostics row: is our silent audio playing, and in which session category.
    var audioStatus: String {
        let session = AVAudioSession.sharedInstance()
        let playing = player?.isPlaying == true ? "playing" : "not playing"
        return "\(playing), \(session.category.rawValue.replacingOccurrences(of: "AVAudioSessionCategory", with: ""))"
    }

    func start(title: String, loop: LoopMaker.Loop) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)

        let player = try AVAudioPlayer(contentsOf: try Self.silentAudioFile())
        player.numberOfLoops = -1
        player.volume = 1
        player.prepareToPlay()
        player.play()
        self.player = player

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "GIF Widget",
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPMediaItemPropertyArtwork: MPMediaItemArtwork(boundsSize: loop.preview.size) { size in
                Self.resized(loop.preview, toFit: size)
            },
        ]
        // Publish the plain Now Playing card first (with its still artwork), then add the
        // animated artwork once the audio is running; setting both at once could leave
        // the card without artwork to tap.
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = .playing
        var published: [String] = []
        if #available(iOS 26.0, *) {
            let keys = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
            let artworkID = "gifwidget-\(loop.video.deletingPathExtension().lastPathComponent)"
            if keys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = Self.animatedArtwork(id: artworkID + "-3x4", loop: loop)
                published.append("3x4")
            }
        }
        if !published.isEmpty {
            let full = info
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard self?.player?.isPlaying == true else { return }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = full
            }
        }
        registerRemoteCommands()
        self.title = title
        lastResult = published.isEmpty
            ? "Playing, but this iOS offers no animated artwork keys (still image only)."
            : "Publishing animated artwork (\(published.joined(separator: ", "))), \(Int(loop.size.width))x\(Int(loop.size.height)), \(String(format: "%.1f", loop.seconds)) s loop."
    }

    func stop() {
        player?.stop()
        player = nil
        // Fully end the session so the player leaves the Lock Screen.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand, center.stopCommand] {
            command.isEnabled = false
        }
        for target in commandTargets {
            center.playCommand.removeTarget(target)
            center.pauseCommand.removeTarget(target)
            center.togglePlayPauseCommand.removeTarget(target)
            center.stopCommand.removeTarget(target)
        }
        commandTargets = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        // Clear again after deactivation: ending the session can refresh the Now Playing card.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        title = nil
    }

    @available(iOS 26.0, *)
    private static func animatedArtwork(id: String, loop: LoopMaker.Loop) -> MPMediaItemAnimatedArtwork {
        let preview = loop.preview
        let video = loop.video
        return MPMediaItemAnimatedArtwork(
            artworkID: id,
            previewImageRequestHandler: { size, completion in completion(resized(preview, toFit: size)) },
            videoAssetFileURLRequestHandler: { _, completion in completion(video) }
        )
    }

    /// The preview scaled to the size iOS asks for (keeping 3:4); the original if no size.
    nonisolated static func resized(_ image: UIImage, toFit size: CGSize) -> UIImage {
        guard size.width > 1, size.height > 1, size.width < image.size.width || size.height < image.size.height else { return image }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let target = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        return DuoMaster.render(size: target) { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.stopCommand.isEnabled = true
        commandTargets = [
            center.playCommand.addTarget { [weak self] _ in
                self?.player?.play()
                return .success
            },
            center.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.stop() }
                return .success
            },
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.stop() }
                return .success
            },
            center.stopCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.stop() }
                return .success
            },
        ]
    }

    /// 2 s of silence (16-bit mono PCM WAV), written once to the caches.
    private static func silentAudioFile() throws -> URL {
        let url = Caches.directory("audio").appendingPathComponent("silence.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let sampleRate: UInt32 = 22_050
        let samples = sampleRate * 2
        let dataSize = samples * 2
        var wav = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + dataSize))
        wav.append(contentsOf: Array("WAVE".utf8))
        wav.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(sampleRate); append(sampleRate * 2); append(UInt16(2)); append(UInt16(16))
        wav.append(contentsOf: Array("data".utf8)); append(dataSize)
        wav.append(Data(count: Int(dataSize)))
        try wav.write(to: url, options: .atomic)
        return url
    }
}

/// "Now looping: <name>, Stop", shown above every tab while a loop is published.
struct NowLoopingBar: View {
    @ObservedObject var looper = LockScreenLooper.shared

    var body: some View {
        if let title = looper.title {
            HStack {
                Image(systemName: "lock.rectangle.stack")
                Text("Now looping: \(title)").lineLimit(1)
                Spacer()
                Button("Stop") { looper.stop() }.buttonStyle(.borderedProminent).controlSize(.small)
                    .accessibilityIdentifier("loop.stop")
            }
            .font(.subheadline)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.thinMaterial)
        }
    }
}
