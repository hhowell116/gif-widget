//
//  LivePhotoMaker.swift
//  GIFWidget
//
//  Builds a Live Photo the Lock Screen accepts as a moving wallpaper.
//
//  Photos pairs any still + movie that share a content identifier (MakerApple
//  key 17 in the still, com.apple.quicktime.content.identifier in the movie),
//  but the Lock Screen's wallpaper check is stricter and undocumented. Without
//  the following it says "Motion not available" (measured on devices by
//  LivePaper / glitter-live / open-wallpaper-engine-mac PR #288):
//  - HEVC Main 8-bit, BT.709, 30 fps, long side <= 1920 px
//  - a `live-photo-info` timed-metadata sample for every video frame
//  - one still-image-time (-1) + still-image-transform (identity) sample at the
//    cover frame, in the 600 timescale, at least 0.5 s into the movie
//  - both metadata tracks referring to the video track (`cdsc`)
//  - a still that shows the same frame as the movie at that time
//

import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import VideoToolbox

enum LivePhotoMaker {
    struct Pair {
        let photo: URL
        let video: URL
        /// Movie and still size in pixels.
        let size: CGSize
        let stillSeconds: Double
        let fps: Int32
    }

    enum MakeError: LocalizedError {
        case noVideoTrack
        case tooShort
        case stillFailed
        case metadataFailed
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "The video has no video track."
            case .tooShort: return "The video is shorter than 1 second."
            case .stillFailed: return "Could not make the still image."
            case .metadataFailed: return "Could not build the Live Photo metadata."
            case .writeFailed(let reason): return "Could not write the video: \(reason)"
            }
        }
    }

    // Frame rate is chosen per movie (30 or 60); see make(from:seconds:format:speed:fps:).
    /// The Lock Screen rejects a cover frame earlier than about 0.33 s.
    static let minimumCoverTime = 0.5

    /// Output shape and size limit for a Live Photo.
    enum Format: String, CaseIterable, Identifiable {
        /// Like an iPhone camera Live Photo (those always work as wallpapers): 3:4
        /// (1440x1920, or 1920x1440 for wide art), 30 fps, 3 s, key frame at 1.5 s,
        /// a silent audio track, and a large key photo.
        case camera
        /// Wide, at the Duo's native inner size. Above the 1920 px long side that
        /// community tests found the Lock Screen needs on normal iPhones; untested on Duo.
        case sharpDuo
        /// Portrait, framed for the folded outer screen.
        case folded
        /// Wide, within the 1920 px long side known to keep Motion.
        case balanced
        /// Square: one Live Photo for the folded screen and the unfolded screen held
        /// either way. Untested whether the Lock Screen keeps Motion for it.
        case square

        var id: String { rawValue }

        var aspect: CGFloat {
            switch self {
            case .sharpDuo, .balanced: return DuoScreen.innerAspect
            case .folded: return DuoScreen.outerAspect
            case .square: return 1
            case .camera: return 3.0 / 4.0
            }
        }

        var maxLongSide: CGFloat {
            switch self {
            case .sharpDuo: return DuoScreen.inner.width // 2670
            case .folded, .balanced, .square, .camera: return 1920
            }
        }

        /// Key photo size: the camera's 4032 class for .camera, else the movie's size cap.
        var stillLongSide: CGFloat { self == .camera ? 4032 : maxLongSide }

        var label: String {
            switch self {
            case .sharpDuo: return "Sharp at Duo size (experimental)"
            case .folded: return "Best when folded (portrait)"
            case .balanced: return "Balanced (wide, max 1920)"
            case .square: return "Square, all orientations (experimental)"
            case .camera: return "Camera-style 3:4 (most compatible)"
            }
        }
    }

    /// The largest crop of `source` with `aspect` (width / height), scaled down so the long
    /// side is at most `maxLongSide`. Never upscales. Even sides.
    static func outputSize(source: CGSize, aspect: CGFloat, maxLongSide: CGFloat = 1920) -> CGSize {
        var crop = source
        if source.width / source.height > aspect {
            crop.width = source.height * aspect
        } else {
            crop.height = source.width / aspect
        }
        let scale = min(1, maxLongSide / max(crop.width, crop.height))
        let even = { (v: CGFloat) in max(2, (v * scale / 2).rounded(.down) * 2) }
        return CGSize(width: even(crop.width), height: even(crop.height))
    }

    /// Expected output for a catalog video, for labels.
    static func expectedSize(width: Int?, height: Int?, format: Format) -> CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return outputSize(source: CGSize(width: width, height: height), aspect: format.aspect, maxLongSide: format.maxLongSide)
    }

    /// `speed`: the Lock Screen plays wallpaper Live Photos slowed down (iOS 17+), so the
    /// source is sped up to compensate. The movie is 60 fps when the source supplies
    /// enough frames at that speed (e.g. 30 fps x 2), else 30 fps. `fps` overrides.
    static func make(
        from source: URL, seconds: Double, format: Format, speed: Double = 1, fps forcedFPS: Int32? = nil,
        enhanceStill: Bool = false
    ) async throws -> Pair {
        let asset = AVURLAsset(url: source)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .video).first else { throw MakeError.noVideoTrack }
        let naturalSize = try await sourceTrack.load(.naturalSize)
        let preferredTransform = try await sourceTrack.load(.preferredTransform)
        let sourceRange = try await sourceTrack.load(.timeRange)
        let sourceFPS = Double(try await sourceTrack.load(.nominalFrameRate))

        // `seconds` of output take `seconds x speed` of source (less if the source is short).
        let sourceSpan = min(seconds * speed, sourceRange.duration.seconds)
        let length = sourceSpan / speed
        guard length >= 1 else { throw MakeError.tooShort }
        let sourceDuration = CMTime(seconds: sourceSpan, preferredTimescale: 600)
        let clipDuration = CMTime(seconds: length, preferredTimescale: 600)
        let fps: Int32 = forcedFPS ?? ((sourceFPS > 0 ? sourceFPS : 30) * speed >= 50 ? 60 : 30)

        // Composition of the first `sourceSpan` seconds, sped up, centre-cropped to the output size.
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MakeError.noVideoTrack
        }
        // Only the needed window of the source is in the composition, so only it is decoded,
        // and the video composition crops and scales to the output size in the same pass.
        try track.insertTimeRange(CMTimeRange(start: sourceRange.start, duration: sourceDuration), of: sourceTrack, at: .zero)
        // Slower than real time: read source frames at their own rate and add blended
        // in-between frames while writing (a time-stretched composition would repeat frames).
        let interpolate = speed < 1
        if speed > 1 {
            composition.scaleTimeRange(CMTimeRange(start: .zero, duration: sourceDuration), toDuration: clipDuration)
        }
        let upright = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        // The Lock Screen is portrait: camera style is always 3:4 portrait, cropped from
        // wide sources too (it used to turn 4:3 landscape for wide art).
        let aspect = format.aspect
        let renderSize = outputSize(
            source: CGSize(width: abs(upright.width), height: abs(upright.height)), aspect: aspect, maxLongSide: format.maxLongSide
        )
        let videoComposition = makeVideoComposition(
            track: track, naturalSize: naturalSize, preferredTransform: preferredTransform,
            renderSize: renderSize, duration: interpolate ? sourceDuration : clipDuration, fps: fps
        )

        let id = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let videoURL = dir.appendingPathComponent("\(id).mov")

        // Camera style: the key frame at the end. The Lock Screen plays the motion leading
        // into the key frame and settles on it, so this plays the whole clip.
        // 0.5x writes 2n - 1 frames for n source frames; otherwise one per output frame.
        let sourceFrames = CMTimeValue(sourceSpan * Double(fps))
        let outputFrames = interpolate ? 2 * sourceFrames - 1 : CMTimeValue(length * Double(fps))
        let stillTime: CMTime
        if format == .camera {
            stillTime = CMTimeConvertScale(
                CMTime(value: max(1, outputFrames - 2), timescale: fps), timescale: 600, method: .roundHalfAwayFromZero
            )
        } else {
            let sharpest = await sharpestFrameTime(
                composition: composition, videoComposition: videoComposition, duration: interpolate ? sourceDuration : clipDuration
            )
            stillTime = interpolate ? CMTimeMultiply(sharpest, multiplier: 2) : sharpest
        }
        try await writeVideo(
            composition: composition, track: track, videoComposition: videoComposition,
            renderSize: renderSize, stillTime: stillTime, id: id, to: videoURL,
            silentAudio: format == .camera, interpolate: interpolate
        )
        // Camera style: the key photo is the encoded movie's own frame (same colour pipeline,
        // BT.709, no enhancement), so the hand-off from motion to still has no colour shift.
        let photoURL: URL
        if format == .camera {
            photoURL = try await writeStill(
                composition: AVURLAsset(url: videoURL), videoComposition: nil, at: stillTime, id: id, in: dir
            )
        } else {
            photoURL = try await writeStill(
                composition: composition, videoComposition: videoComposition, at: stillTime, id: id, in: dir,
                enhanceTo: enhanceStill ? format.stillLongSide : nil
            )
        }
        return Pair(photo: photoURL, video: videoURL, size: renderSize, stillSeconds: stillTime.seconds, fps: fps)
    }

    // MARK: Cover frame

    /// The sharpest frame in the middle of the clip (40-70 %, never before 0.5 s; the Lock
    /// Screen plays up to this frame and settles on it), by variance of the Laplacian on a
    /// small greyscale copy, snapped to a frame and expressed in the 600 timescale.
    private static func sharpestFrameTime(
        composition: AVAsset,
        videoComposition: AVVideoComposition,
        duration: CMTime
    ) async -> CMTime {
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let frameRate = videoComposition.frameDuration.timescale
        let fps = Double(frameRate)
        let firstFrame = Int((max(minimumCoverTime, duration.seconds * 0.4) * fps).rounded(.up))
        let lastFrame = max(firstFrame, min(Int(duration.seconds * fps) - 2, Int(duration.seconds * 0.7 * fps)))
        let step = max(1, (lastFrame - firstFrame) / 10)
        var best = (frame: max(firstFrame, Int(duration.seconds * fps / 2)), score: -1.0)
        for frame in stride(from: firstFrame, through: lastFrame, by: step) {
            let time = CMTime(value: CMTimeValue(frame), timescale: frameRate)
            guard let image = try? await generator.image(at: time).image else { continue }
            let score = sharpness(image)
            if score > best.score { best = (frame, score) }
        }
        return CMTimeConvertScale(
            CMTime(value: CMTimeValue(best.frame), timescale: frameRate), timescale: 600, method: .roundHalfAwayFromZero
        )
    }

    private static func sharpness(_ image: CGImage) -> Double {
        let width = image.width, height = image.height
        guard width > 2, height > 2 else { return 0 }
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0, sumSquares = 0.0, count = 0.0
        for y in 1 ..< height - 1 {
            for x in 1 ..< width - 1 {
                let i = y * width + x
                let laplacian = 4 * Double(pixels[i]) - Double(pixels[i - 1]) - Double(pixels[i + 1])
                    - Double(pixels[i - width]) - Double(pixels[i + width])
                sum += laplacian
                sumSquares += laplacian * laplacian
                count += 1
            }
        }
        let mean = sum / count
        return sumSquares / count - mean * mean
    }

    // MARK: Video

    private static func makeVideoComposition(
        track: AVAssetTrack,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        renderSize: CGSize,
        duration: CMTime,
        fps: Int32
    ) -> AVMutableVideoComposition {
        // Upright source rect, then scale to fill the render size and centre it.
        let upright = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let scale = max(renderSize.width / abs(upright.width), renderSize.height / abs(upright.height))
        let scaledWidth = abs(upright.width) * scale
        let scaledHeight = abs(upright.height) * scale
        let transform = preferredTransform
            .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(
                translationX: (renderSize.width - scaledWidth) / 2,
                y: (renderSize.height - scaledHeight) / 2
            ))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: fps)
        composition.instructions = [instruction]
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    /// Writes the movie with `stillTime` (600 timescale) as the cover frame.
    private static func writeVideo(
        composition: AVAsset,
        track: AVAssetTrack,
        videoComposition: AVVideoComposition,
        renderSize: CGSize,
        stillTime: CMTime,
        id: String,
        to url: URL,
        silentAudio: Bool = false,
        interpolate: Bool = false
    ) async throws {
        // 30 or 60, as chosen for this movie
        let frameRate = videoComposition.frameDuration.timescale
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )
        output.videoComposition = videoComposition
        // 0.5x holds the previous frame while reading the next: do not share the reader pool.
        output.alwaysCopiesSampleData = interpolate
        guard reader.canAdd(output) else { throw MakeError.writeFailed("reader output") }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let idItem = AVMutableMetadataItem()
        idItem.identifier = .quickTimeMetadataContentIdentifier
        idItem.dataType = kCMMetadataBaseDataType_UTF8 as String
        idItem.value = id as NSString
        // The camera also writes a vitality score; Photos uses it to decide whether
        // the Live Photo plays (Live on by default, listed under Live Photos).
        let vitality = AVMutableMetadataItem()
        vitality.keySpace = .quickTimeMetadata
        vitality.key = "com.apple.quicktime.live-photo.vitality-score" as NSString
        vitality.dataType = kCMMetadataBaseDataType_Float32 as String
        vitality.value = NSNumber(value: Float(1.0))
        let vitalityVersion = AVMutableMetadataItem()
        vitalityVersion.keySpace = .quickTimeMetadata
        vitalityVersion.key = "com.apple.quicktime.live-photo.vitality-scoring-version" as NSString
        vitalityVersion.dataType = kCMMetadataBaseDataType_SInt64 as String
        vitalityVersion.value = NSNumber(value: Int64(4))
        writer.metadata = [idItem, vitality, vitalityVersion]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                // About 0.15 bits per pixel per frame: ~12 Mbit/s at 1920x1350, ~22 at 2670x1878
                AVVideoAverageBitRateKey: min(50_000_000, max(12_000_000, Int(renderSize.width * renderSize.height * Double(frameRate) * 0.15))),
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalKey: frameRate / 2, // a key frame every 0.5 s
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        let infoFormat = try LivePhotoMetadata.infoFormatDescription()
        let stillFormat = try LivePhotoMetadata.stillFormatDescription()
        let infoInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: infoFormat)
        let stillInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: stillFormat)
        for input in [videoInput, infoInput, stillInput] {
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw MakeError.writeFailed("cannot add input") }
            writer.add(input)
        }
        // Frames go in as pixel buffers so 0.5x can add blended in-between frames.
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(renderSize.width),
            kCVPixelBufferHeightKey as String: Int(renderSize.height),
        ])
        // Camera Live Photos always carry audio; a silent AAC track mimics that.
        var audioInput: AVAssetWriterInput?
        if silentAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: SilentAudio.sampleRate,
                AVEncoderBitRateKey: 64_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }
        var audioSamples: Int64 = 0

        // `cdsc`: metadata tracks describe the video track.
        let referent = AVAssetTrack.AssociationType.metadataReferent.rawValue
        for input in [infoInput, stillInput] where input.canAddTrackAssociation(withTrackOf: videoInput, type: referent) {
            input.addTrackAssociation(withTrackOf: videoInput, type: referent)
        }

        guard reader.startReading() else { throw MakeError.writeFailed(reader.error?.localizedDescription ?? "reader") }
        guard writer.startWriting() else { throw MakeError.writeFailed(writer.error?.localizedDescription ?? "writer") }
        writer.startSession(atSourceTime: .zero)

        let frameDuration = CMTime(value: 1, timescale: frameRate)
        guard stillInput.append(try LivePhotoMetadata.stillSample(format: stillFormat, at: stillTime)) else {
            throw MakeError.writeFailed(writer.error?.localizedDescription ?? "still metadata")
        }
        stillInput.markAsFinished()

        // Run the whole read/encode pump on a dedicated thread. copyNextSampleBuffer() blocks
        // and the HEVC encoder applies backpressure; doing this on the Swift cooperative pool
        // (with Task.sleep waits) could starve it and deadlock, especially at 0.5x which writes
        // twice as many frames. A plain thread may block freely.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                // Spin until the input accepts more; returns false only if the writer failed.
                func ready(_ input: AVAssetWriterInput) -> Bool {
                    while !input.isReadyForMoreMediaData {
                        if writer.status == .failed || writer.status == .cancelled { return false }
                        Thread.sleep(forTimeInterval: 0.002)
                    }
                    return true
                }
                var outputIndex: CMTimeValue = 0
                var lastFrameEnd = 0.0
                func appendAudio(until seconds: Double) -> Bool {
                    guard let audioInput else { return true }
                    while Double(audioSamples) / SilentAudio.sampleRate < seconds {
                        guard ready(audioInput) else { return false }
                        guard let buffer = SilentAudio.buffer(at: audioSamples, frames: 1024) else { return true }
                        guard audioInput.append(buffer) else { return false }
                        audioSamples += 1024
                    }
                    return true
                }
                func emit(_ buffer: CVPixelBuffer) -> Bool {
                    let time = CMTime(value: outputIndex, timescale: frameRate)
                    guard ready(videoInput), adaptor.append(buffer, withPresentationTime: time) else { return false }
                    guard ready(infoInput),
                          let info = try? LivePhotoMetadata.infoSample(format: infoFormat, at: time, duration: frameDuration),
                          infoInput.append(info) else { return false }
                    outputIndex += 1
                    lastFrameEnd = CMTime(value: outputIndex, timescale: frameRate).seconds
                    return appendAudio(until: lastFrameEnd)
                }

                var previous: CVPixelBuffer?
                var ok = true
                while let sample = output.copyNextSampleBuffer() {
                    guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                    if interpolate {
                        // 0.5x: each source frame, then a blend of it and the next, so motion
                        // stays smooth instead of showing every frame twice.
                        if let previous {
                            if !emit(previous) { ok = false; break }
                            let blend = blended(previous, buffer, pool: adaptor.pixelBufferPool) ?? previous
                            if !emit(blend) { ok = false; break }
                        }
                        previous = buffer
                    } else if !emit(buffer) {
                        ok = false; break
                    }
                }
                if ok, interpolate, let previous { ok = emit(previous) }
                _ = appendAudio(until: lastFrameEnd)
                if !ok || reader.status == .failed {
                    reader.cancelReading()
                    writer.cancelWriting()
                    continuation.resume(throwing: MakeError.writeFailed(writer.error?.localizedDescription
                        ?? reader.error?.localizedDescription ?? "writer/reader stopped"))
                    return
                }
                videoInput.markAsFinished()
                infoInput.markAsFinished()
                audioInput?.markAsFinished()
                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: MakeError.writeFailed(
                            writer.error?.localizedDescription ?? "status \(writer.status.rawValue)"))
                    }
                }
            }
        }
    }

    // MARK: Still

    /// Renders the cover frame from the same composition (same crop, same time) and
    /// tags it with the content identifier. HEIC like the camera, JPEG as a fallback.
    private static func writeStill(
        composition: AVAsset,
        videoComposition: AVVideoComposition?,
        at time: CMTime,
        id: String,
        in dir: URL,
        enhanceTo longSide: CGFloat? = nil
    ) async throws -> URL {
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var image = try await generator.image(at: time).image
        // Key photo: AI-upscale a small source to the format's size (the Lock Screen accepts
        // a still larger than the movie when it shows the same frame).
        if let longSide, CGFloat(max(image.width, image.height)) < longSide * 0.95 {
            let scale = longSide / CGFloat(max(image.width, image.height))
            let target = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
            if let enhanced = Upscaler.resize(UIImage(cgImage: image), to: target, enhance: true).0.cgImage {
                image = enhanced
            }
        }

        for (type, ext) in [(UTType.heic, "heic"), (UTType.jpeg, "jpg")] {
            let url = dir.appendingPathComponent("\(id).\(ext)")
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { continue }
            let properties: [CFString: Any] = [
                kCGImagePropertyMakerAppleDictionary: ["17": id],
                kCGImageDestinationLossyCompressionQuality: 0.95,
            ]
            CGImageDestinationAddImage(dest, image, properties as CFDictionary)
            if CGImageDestinationFinalize(dest) { return url }
        }
        throw MakeError.stillFailed
    }
}

/// Silent 16-bit mono PCM buffers (the writer encodes them to AAC).
enum SilentAudio {
    static let sampleRate = 44_100.0

    private static let format: CMAudioFormatDescription? = {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0
        )
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description
        )
        return description
    }()

    static func buffer(at sample: Int64, frames: Int) -> CMSampleBuffer? {
        guard let format else { return nil }
        let length = frames * 2
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: sample, timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &buffer
        )
        return buffer
    }
}

extension LivePhotoMaker {
    /// The average of two bi-planar 4:2:0 frames (both planes), for 0.5x in-between frames.
    static func blended(_ a: CVPixelBuffer, _ b: CVPixelBuffer, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        guard let pool, CVPixelBufferGetPlaneCount(a) == 2, CVPixelBufferGetPlaneCount(b) == 2 else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess, let out = made else { return nil }
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        for plane in 0 ..< 2 {
            guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, plane),
                  let pb = CVPixelBufferGetBaseAddressOfPlane(b, plane),
                  let po = CVPixelBufferGetBaseAddressOfPlane(out, plane) else { return nil }
            let rows = min(CVPixelBufferGetHeightOfPlane(a, plane), CVPixelBufferGetHeightOfPlane(out, plane))
            // Bytes per row of real data (width x bytes per pixel: 1 for Y, 2 for CbCr).
            let rowBytes = min(CVPixelBufferGetWidthOfPlane(a, plane), CVPixelBufferGetWidthOfPlane(out, plane)) * (plane == 0 ? 1 : 2)
            let strideA = CVPixelBufferGetBytesPerRowOfPlane(a, plane)
            let strideB = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
            let strideO = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
            // Eight bytes at a time: avg = (a & b) + ((a ^ b) >> 1) per byte (rounds down).
            let words = rowBytes / 8
            let lowMask: UInt64 = 0x7F7F_7F7F_7F7F_7F7F
            for row in 0 ..< rows {
                let ra = pa.advanced(by: row * strideA)
                let rb = pb.advanced(by: row * strideB)
                let ro = po.advanced(by: row * strideO)
                for w in 0 ..< words {
                    let x = ra.loadUnaligned(fromByteOffset: w * 8, as: UInt64.self)
                    let y = rb.loadUnaligned(fromByteOffset: w * 8, as: UInt64.self)
                    ro.storeBytes(of: (x & y) &+ (((x ^ y) >> 1) & lowMask), toByteOffset: w * 8, as: UInt64.self)
                }
                let ta = ra.assumingMemoryBound(to: UInt8.self)
                let tb = rb.assumingMemoryBound(to: UInt8.self)
                let to = ro.assumingMemoryBound(to: UInt8.self)
                for i in (words * 8) ..< rowBytes {
                    to[i] = UInt8((UInt16(ta[i]) + UInt16(tb[i])) >> 1)
                }
            }
        }
        // Keep the colour tags (BT.709) of the source frames.
        CVBufferPropagateAttachments(a, out)
        return out
    }
}

extension LivePhotoMaker {
    /// Waits for an input to accept data. Throws instead of spinning forever when the
    /// writer has failed (it never becomes ready then) or nothing happens for 30 s.
    static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        // Driven by readiness, not a tight timer: the simulator's software HEVC encoder can
        // apply backpressure for many seconds. The writer-status check is what prevents the
        // endless wait a failed writer would otherwise cause (it never becomes ready). The
        // long wall-clock cap is only a last-resort guard against a silent deadlock.
        let deadline = Date().addingTimeInterval(300)
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed || writer.status == .cancelled {
                throw MakeError.writeFailed(writer.error?.localizedDescription ?? "writer stopped")
            }
            if Date() > deadline { throw MakeError.writeFailed("writer not ready for 300 s") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
