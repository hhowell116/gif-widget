//
//  LivePhotoMaker.swift
//  GIFWidget
//
//  Builds a Live Photo pair from a video:
//  - a JPEG whose Apple maker note (key "17") holds a content identifier
//  - a MOV (first `seconds` of the video) with the same identifier in
//    com.apple.quicktime.content.identifier, plus a timed
//    com.apple.quicktime.still-image-time item marking the key frame.
//  Photos pairs the two when both are added in one PHAssetCreationRequest.
//

import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum LivePhotoMaker {
    struct Pair {
        let photo: URL
        let video: URL
    }

    enum MakeError: LocalizedError {
        case noVideoTrack
        case stillFailed
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "The video has no video track."
            case .stillFailed: return "Could not make the still image."
            case .writeFailed(let reason): return "Could not write the video: \(reason)"
            }
        }
    }

    static func make(from source: URL, seconds: Double) async throws -> Pair {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MakeError.noVideoTrack }
        let duration = try await asset.load(.duration).seconds
        let clipLength = min(seconds, duration.isFinite && duration > 0 ? duration : seconds)
        let stillTime = CMTime(seconds: clipLength / 2, preferredTimescale: 600)

        let id = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let photoURL = dir.appendingPathComponent("photo.jpg")
        let videoURL = dir.appendingPathComponent("video.mov")

        try await writeStill(asset: asset, at: stillTime, id: id, to: photoURL)
        try await writeVideo(asset: asset, track: track, length: clipLength, stillTime: stillTime, id: id, to: videoURL)
        return Pair(photo: photoURL, video: videoURL)
    }

    private static func writeStill(asset: AVAsset, at time: CMTime, id: String, to url: URL) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: time).image

        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw MakeError.stillFailed
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: ["17": id],
            kCGImageDestinationLossyCompressionQuality: 0.92,
        ]
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw MakeError.stillFailed }
    }

    private static func writeVideo(
        asset: AVAsset,
        track: AVAssetTrack,
        length: Double,
        stillTime: CMTime,
        id: String,
        to url: URL
    ) async throws {
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: length, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.metadata = [metadataItem(key: "com.apple.quicktime.content.identifier", value: id as NSString,
                                        dataType: "com.apple.metadata.datatype.UTF-8")]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(naturalSize.width),
            AVVideoHeightKey: Int(naturalSize.height),
        ])
        videoInput.transform = transform
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)

        // Timed metadata track: still-image-time marks the key photo.
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
                "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
                "com.apple.metadata.datatype.int8",
        ]
        var description: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray,
            formatDescriptionOut: &description
        )
        let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        writer.add(metadataInput)

        guard reader.startReading() else {
            throw MakeError.writeFailed(reader.error?.localizedDescription ?? "reader did not start")
        }
        guard writer.startWriting() else {
            throw MakeError.writeFailed(writer.error?.localizedDescription ?? "writer did not start")
        }
        writer.startSession(atSourceTime: .zero)

        let stillItem = metadataItem(key: "com.apple.quicktime.still-image-time", value: NSNumber(value: Int8(0)),
                                     dataType: "com.apple.metadata.datatype.int8")
        adaptor.append(AVTimedMetadataGroup(
            items: [stillItem],
            timeRange: CMTimeRange(start: stillTime, duration: CMTime(value: 1, timescale: 600))
        ))
        metadataInput.markAsFinished()

        let queue = DispatchQueue(label: "live-photo-writer")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            videoInput.requestMediaDataWhenReady(on: queue) {
                while videoInput.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer() {
                        if !videoInput.append(buffer) {
                            reader.cancelReading()
                            videoInput.markAsFinished()
                            continuation.resume()
                            return
                        }
                    } else {
                        videoInput.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw MakeError.writeFailed(writer.error?.localizedDescription ?? "status \(writer.status.rawValue)")
        }
    }

    private static func metadataItem(key: String, value: NSCopying & NSObjectProtocol, dataType: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = key as NSString
        item.value = value
        item.dataType = dataType
        return item
    }
}
