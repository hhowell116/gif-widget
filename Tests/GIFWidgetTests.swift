//
//  GIFWidgetTests.swift
//  Unit tests for the pipeline the widget and app share (run in the simulator, hosted
//  by the app so the bundled GIFs and the Core ML model are available).
//

import XCTest
@testable import GIFWidget

extension XCTestCase {
    /// Metrics as text attachments (test stdout does not reach the CI log).
    func metric(_ text: String) {
        print(text)
        let attachment = XCTAttachment(string: text)
        attachment.name = "metric"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class FramePipelineTests: XCTestCase {
    /// Widget pixel sizes like an iPhone and the larger unfolded iPhone Duo (3x).
    private let widgetSizes: [(String, CGSize)] = [
        ("small", CGSize(width: 510, height: 510)),
        ("medium", CGSize(width: 1092, height: 510)),
        ("large", CGSize(width: 1092, height: 1146)),
        ("duo-large", CGSize(width: 1560, height: 1620)),
    ]
    private let widgetLimit = 30 * 1024 * 1024
    private let budget = 18 * 1024 * 1024

    func testBundledGIFsStayWithinWidgetMemoryForEveryQuality() throws {
        let items = GIFLibrary.all
        XCTAssertFalse(items.isEmpty, "no bundled GIFs")
        for item in items {
            for (name, pixels) in widgetSizes {
                for fps in [nil, 15.0, 24.0] as [Double?] {
                    let (gif, plan) = try GIFDecoder.decode(
                        url: item.url, widgetPixels: pixels, maxFrames: 72, memoryBudget: budget, targetFPS: fps
                    )
                    let label = "\(item.id) \(name) fps=\(fps.map { String($0) } ?? "sharp")"
                    XCTAssertLessThanOrEqual(gif.bitmapBytes, Int(Double(budget) * 1.1), label)
                    XCTAssertLessThan(gif.bitmapBytes, widgetLimit, label)
                    // WidgetKit's archive limit: each frame under ~1.44x the widget's pixel area.
                    XCTAssertLessThanOrEqual(
                        Double(gif.pixelSize.width * gif.pixelSize.height),
                        Double(pixels.width * pixels.height) * 1.44, label
                    )
                    if let fps {
                        let rate = Double(gif.frames.count) / max(gif.totalDuration, 0.01)
                        XCTAssertGreaterThanOrEqual(rate, min(fps, Double(plan.count) / gif.totalDuration) * 0.9, label)
                    }
                    metric("PIPELINE \(label): \(gif.frames.count) frames \(Int(gif.pixelSize.width))x\(Int(gif.pixelSize.height)), \(gif.bitmapBytes / 1024) KB")
                }
            }
        }
    }

    func testEffectsStayWithinWidgetBudget() {
        let crop = DuoMaster.render(size: CGSize(width: 1200, height: 1260)) { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1260))
        }
        for effect in WallpaperEffect.allCases {
            let start = Date()
            let result = EffectRenderer.render(crop: crop, effect: effect, target: CGSize(width: 1092, height: 1146), preview: false)
            let bytes = result.frames.reduce(0) { $0 + Int($1.size.width * $1.size.height * 4) }
                + Int(result.base.size.width * result.base.size.height * 4)
            XCTAssertLessThan(bytes, widgetLimit, effect.rawValue)
            XCTAssertGreaterThanOrEqual(result.frames.count, 24, effect.rawValue)
            metric("EFFECT \(effect.rawValue): \(result.frames.count) frames, \(bytes / 1024) KB, \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        }
    }

    /// The calibrated "animate a slot" path keeps the wallpaper at the slot's on-screen
    /// pixel size, so the widget lines up 1:1 with the wallpaper (scale ~1.00). The still
    /// base carries the full-resolution slot crop; only the transparent effect overlay
    /// may be smaller.
    func testSlotRenderKeepsOnScreenScale() {
        // A "screenshot" with a small widget slot at @3x (170 pt widget = 510 px).
        let widgetPx = CGSize(width: 510, height: 510)
        let screenshot = DuoMaster.render(size: CGSize(width: 1206, height: 2622)) { ctx in
            UIColor.purple.setFill(); ctx.fill(CGRect(origin: .zero, size: CGSize(width: 1206, height: 2622)))
        }
        let slot = CalibratedSlot(rect: CGRect(x: 90, y: 300, width: 510, height: 510), family: "small")
        let results = SlotDesigner.render(
            screenshot: screenshot.cgImage!, slots: [slot], effect: .embers, strokes: [], brush: 0.06, feather: 0.03
        )
        let result = try! XCTUnwrap(results.first)
        // Base = exactly the slot's pixels: scale against the widget size is 1.00.
        let scale = max(result.base.size.width, result.base.size.height) / max(widgetPx.width, widgetPx.height)
        metric("SCALE slot base \(Int(result.base.size.width))x\(Int(result.base.size.height)) vs widget \(Int(widgetPx.width))x\(Int(widgetPx.height)) = \(String(format: "%.3f", scale))")
        XCTAssertEqual(scale, 1.0, accuracy: 0.02, "slot base must be the on-screen size of the slot")
        XCTAssertEqual(result.base.size.width / result.base.size.height, 1.0, accuracy: 0.01, "no letterbox")
        XCTAssertTrue(result.isOverlay)
    }

    func testRecipeCodeRoundTrip() {
        let recipe = AnimationRecipe(wallpaperID: "0wvj2x", master: .original, effect: .embers,
                                     crop: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.25))
        let parsed = AnimationRecipe(code: recipe.code)
        XCTAssertEqual(parsed?.wallpaperID, "0wvj2x")
        XCTAssertEqual(parsed?.effect, .embers)
        XCTAssertEqual(parsed?.crop.minX ?? 0, 0.1, accuracy: 0.0001)
        XCTAssertNil(AnimationRecipe(code: "nonsense"))
    }

    func testCoverRectNeverPads() {
        let rect = DuoMaster.coverRect(source: CGSize(width: 2160, height: 3840), aspect: DuoScreen.innerAspect,
                                       focal: CGPoint(x: 0.9, y: 0.1))
        XCTAssertGreaterThanOrEqual(rect.minX, 0)
        XCTAssertGreaterThanOrEqual(rect.minY, 0)
        XCTAssertLessThanOrEqual(rect.maxX, 2160.5)
        XCTAssertEqual(rect.width / rect.height, DuoScreen.innerAspect, accuracy: 0.01)
    }
}

final class CalibrationTests: XCTestCase {
    func testDetectsMagentaWidgets() throws {
        let screen = CGSize(width: 1398, height: 2034)
        let small = CGRect(x: 90, y: 300, width: 470, height: 470)
        let medium = CGRect(x: 90, y: 1000, width: 1218, height: 470)
        let image = DuoMaster.render(size: screen) { ctx in
            UIColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: screen))
            UIColor(red: 1, green: 0, blue: 1, alpha: 1).setFill()
            UIBezierPath(roundedRect: small, cornerRadius: 60).fill()
            UIBezierPath(roundedRect: medium, cornerRadius: 60).fill()
        }
        let slots = CalibrationDetector.detect(try XCTUnwrap(image.cgImage))
        XCTAssertEqual(slots.count, 2)
        let found = slots.map(\.rect)
        XCTAssertEqual(found[0].minX, small.minX, accuracy: 3)
        XCTAssertEqual(found[0].width, small.width, accuracy: 4)
        XCTAssertEqual(found[1].height, medium.height, accuracy: 4)
        XCTAssertEqual(slots[1].family, "medium")
    }
}

final class UpscalerTests: XCTestCase {
    func testUpscalesToExactSize() throws {
        let image = DuoMaster.render(size: CGSize(width: 300, height: 400)) { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        let start = Date()
        let (output, method) = Upscaler.resize(image, to: CGSize(width: 600, height: 800), enhance: true)
        XCTAssertEqual(output.size.width, 600)
        XCTAssertEqual(output.size.height, 800)
        metric("UPSCALER method=\(method.rawValue) bundled=\(Upscaler.isBundled) in \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
        if Upscaler.isBundled { XCTAssertEqual(method, .ai) }
    }
}

import AVFoundation

final class LivePhotoMakerTests: XCTestCase {
    /// Runs `work`, failing the test (instead of hanging) if it takes longer than `seconds`.
    /// Software HEVC in the simulator can stall; this keeps the job from running for hours.
    private struct Box<V>: @unchecked Sendable { let value: V }
    private func withDeadline<T>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: Box<T>.self) { group in
            group.addTask { Box(value: try await work()) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "timed out after \(Int(seconds)) s"])
            }
            let result = try await group.next()!
            group.cancelAll()
            return result.value
        }
    }

    /// A 360x640, 2.5 s, 30 fps H.264 clip with a bar moving every frame (small so the
    /// simulators software HEVC re-encode in make() stays fast).
    private func makeSourceVideo() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("source-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 360, AVVideoHeightKey: 640,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 360, kCVPixelBufferHeightKey as String: 640,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ..< 75 {
            try await LivePhotoMaker.waitUntilReady(input, writer: writer)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixel = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixel, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixel), width: 360, height: 640, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            context.setFillColor(UIColor.darkGray.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 640))
            context.setFillColor(UIColor.orange.cgColor)
            context.fill(CGRect(x: frame * 4, y: 0, width: 40, height: 640)) // moves 4 px a frame
            CVPixelBufferUnlockBaseAddress(pixel, [])
            adaptor.append(pixel, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    /// Mean absolute luma difference between consecutive frames (small greyscale copies).
    private func consecutiveDifferences(_ movie: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: movie)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        reader.startReading()
        var previous: [UInt8]?
        var differences: [Double] = []
        while let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let w = CVPixelBufferGetWidthOfPlane(buffer, 0), h = CVPixelBufferGetHeightOfPlane(buffer, 0)
            var luma: [UInt8] = []
            // Every pixel of every 16th row: a few-pixel move must show up.
            for y in Swift.stride(from: 0, to: h, by: 16) { for x in 0 ..< w { luma.append(base[y * stride + x]) } }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            if let previous {
                let sum = zip(previous, luma).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                differences.append(Double(sum) / Double(luma.count))
            }
            previous = luma
        }
        return differences
    }

    func testHalfSpeedHasNoRepeatedFrames() async throws {
        let source = try await makeSourceVideo()
        let start = Date()
        let pair = try await withDeadline(120) { try await LivePhotoMaker.make(from: source, seconds: 3, format: .camera, speed: 0.5, fps: 30) }
        metric("LIVEPHOTO 0.5x made \(Int(pair.size.width))x\(Int(pair.size.height)) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        let differences = try await consecutiveDifferences(pair.video)
        let repeats = differences.filter { $0 < 0.05 }.count
        metric("LIVEPHOTO 0.5x frames \(differences.count + 1), repeated \(repeats), min diff \(String(format: "%.3f", differences.min() ?? -1))")
        XCTAssertGreaterThan(differences.count, 60)
        XCTAssertEqual(repeats, 0, "0.5x output has repeated consecutive frames")
        XCTAssertEqual(pair.size.width / pair.size.height, 0.75, accuracy: 0.01, "camera style must be portrait 3:4")
    }

    func testNormalSpeedIsPortraitAndQuick() async throws {
        let source = try await makeSourceVideo()
        let start = Date()
        let pair = try await withDeadline(120) { try await LivePhotoMaker.make(from: source, seconds: 3, format: .camera, speed: 1.5, fps: 30) }
        let seconds = Date().timeIntervalSince(start)
        metric("LIVEPHOTO 1.5x made \(Int(pair.size.width))x\(Int(pair.size.height)) in \(String(format: "%.1f", seconds))s")
        XCTAssertEqual(pair.size.width / pair.size.height, 0.75, accuracy: 0.01)
        XCTAssertLessThan(seconds, 90)
    }
}
