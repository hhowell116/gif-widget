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

    static let frameRate: Int32 = 30
    /// The Lock Screen rejects a cover frame earlier than about 0.33 s.
    static let minimumCoverTime = 0.5

    /// iPhone Duo inner screen aspect (1878x2670), scaled to the 1920 px long side the Lock Screen accepts.
    static func outputSize() -> CGSize {
        let aspect = ScreenCrop.inner.size.width / ScreenCrop.inner.size.height
        let width = (1920 * aspect / 2).rounded(.down) * 2
        return CGSize(width: width, height: 1920)
    }

    static func make(from source: URL, seconds: Double) async throws -> Pair {
        let asset = AVURLAsset(url: source)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .video).first else { throw MakeError.noVideoTrack }
        let naturalSize = try await sourceTrack.load(.naturalSize)
        let preferredTransform = try await sourceTrack.load(.preferredTransform)
        let sourceRange = try await sourceTrack.load(.timeRange)

        let length = min(seconds, sourceRange.duration.seconds)
        guard length >= 1 else { throw MakeError.tooShort }
        let clipDuration = CMTime(seconds: length, preferredTimescale: 600)

        // Composition of the first `length` seconds, centre-cropped to the output size.
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MakeError.noVideoTrack
        }
        try track.insertTimeRange(CMTimeRange(start: sourceRange.start, duration: clipDuration), of: sourceTrack, at: .zero)
        let renderSize = outputSize()
        let videoComposition = makeVideoComposition(
            track: track, naturalSize: naturalSize, preferredTransform: preferredTransform,
            renderSize: renderSize, duration: clipDuration
        )

        let id = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let videoURL = dir.appendingPathComponent("\(id).mov")

        let stillTime = try await writeVideo(
            composition: composition, track: track, videoComposition: videoComposition,
            renderSize: renderSize, duration: clipDuration, id: id, to: videoURL
        )
        let photoURL = try await writeStill(
            composition: composition, videoComposition: videoComposition, at: stillTime, id: id, in: dir
        )
        return Pair(photo: photoURL, video: videoURL)
    }

    // MARK: Video

    private static func makeVideoComposition(
        track: AVAssetTrack,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        renderSize: CGSize,
        duration: CMTime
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
        composition.frameDuration = CMTime(value: 1, timescale: frameRate)
        composition.instructions = [instruction]
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    /// Writes the movie and returns the cover frame's time.
    private static func writeVideo(
        composition: AVAsset,
        track: AVAssetTrack,
        videoComposition: AVVideoComposition,
        renderSize: CGSize,
        duration: CMTime,
        id: String,
        to url: URL
    ) async throws -> CMTime {
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )
        output.videoComposition = videoComposition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MakeError.writeFailed("reader output") }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let idItem = AVMutableMetadataItem()
        idItem.identifier = .quickTimeMetadataContentIdentifier
        idItem.dataType = kCMMetadataBaseDataType_UTF8 as String
        idItem.value = id as NSString
        writer.metadata = [idItem]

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
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalKey: frameRate,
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
        // `cdsc`: metadata tracks describe the video track.
        let referent = AVAssetTrack.AssociationType.metadataReferent.rawValue
        for input in [infoInput, stillInput] where input.canAddTrackAssociation(withTrackOf: videoInput, type: referent) {
            input.addTrackAssociation(withTrackOf: videoInput, type: referent)
        }

        guard reader.startReading() else { throw MakeError.writeFailed(reader.error?.localizedDescription ?? "reader") }
        guard writer.startWriting() else { throw MakeError.writeFailed(writer.error?.localizedDescription ?? "writer") }
        writer.startSession(atSourceTime: .zero)

        // Cover frame in the middle (never before 0.5 s), snapped to a frame, in the 600 timescale.
        let frameDuration = CMTime(value: 1, timescale: frameRate)
        let middle = max(minimumCoverTime, duration.seconds / 2)
        let frameIndex = CMTimeValue((middle * Double(frameRate)).rounded(.down))
        let stillTime = CMTimeConvertScale(
            CMTime(value: frameIndex, timescale: frameRate), timescale: 600, method: .roundHalfAwayFromZero
        )
        guard stillInput.append(try LivePhotoMetadata.stillSample(format: stillFormat, at: stillTime)) else {
            throw MakeError.writeFailed(writer.error?.localizedDescription ?? "still metadata")
        }
        stillInput.markAsFinished()

        do {
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetImageBuffer(sample) != nil else { continue }
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                while !videoInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
                guard videoInput.append(sample) else {
                    throw MakeError.writeFailed(writer.error?.localizedDescription ?? "video frame")
                }
                // One live-photo-info record per frame, as the camera writes.
                while !infoInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
                let info = try LivePhotoMetadata.infoSample(format: infoFormat, at: time, duration: frameDuration)
                guard infoInput.append(info) else {
                    throw MakeError.writeFailed(writer.error?.localizedDescription ?? "info metadata")
                }
            }
            if reader.status == .failed {
                throw MakeError.writeFailed(reader.error?.localizedDescription ?? "reader failed")
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }

        videoInput.markAsFinished()
        infoInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw MakeError.writeFailed(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")
        }
        return stillTime
    }

    // MARK: Still

    /// Renders the cover frame from the same composition (same crop, same time) and
    /// tags it with the content identifier. HEIC like the camera, JPEG as a fallback.
    private static func writeStill(
        composition: AVAsset,
        videoComposition: AVVideoComposition,
        at time: CMTime,
        id: String,
        in dir: URL
    ) async throws -> URL {
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image

        for (type, ext) in [(UTType.heic, "heic"), (UTType.jpeg, "jpg")] {
            let url = dir.appendingPathComponent("\(id).\(ext)")
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { continue }
            let properties: [CFString: Any] = [
                kCGImagePropertyMakerAppleDictionary: ["17": id],
                kCGImageDestinationLossyCompressionQuality: 0.92,
            ]
            CGImageDestinationAddImage(dest, image, properties as CFDictionary)
            if CGImageDestinationFinalize(dest) { return url }
        }
        throw MakeError.stillFailed
    }
}
