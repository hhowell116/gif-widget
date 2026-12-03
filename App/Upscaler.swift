//
//  Upscaler.swift
//  GIFWidget
//
//  "Enhance (AI upscale)": when a source has fewer pixels than the target, upscale
//  with Real-ESRGAN's realesr-animevideov3 (BSD-3-Clause, converted to Core ML in CI
//  by tools/convert_sr_model.py) instead of letting iOS stretch it. The model takes
//  256x256 tiles and returns them 4x; tiles overlap by 16 px so seams fall in the
//  discarded margins, and each tile is scaled straight to the target size so memory
//  stays near the size of the output. Falls back to Lanczos if the model is missing.
//

import CoreImage
import CoreML
import UIKit

enum Upscaler {
    static let tile = 256
    static let overlap = 16
    static let modelScale: CGFloat = 4
    /// The model works at 4x and is then scaled down, so its cost is per source tile: worth
    /// it for big enlargements, not small ones (a 4K portrait at 1.24x took ~180 tiles).
    /// Below this, Lanczos: nearly as good, and seconds instead of minutes.
    static let aiMinimumScale: CGFloat = 1.5

    enum Method: String {
        case none = "native"
        case ai = "AI enhanced"
        case lanczos = "Lanczos"
    }

    private static let model: MLModel? = {
        guard let url = Bundle.main.url(forResource: "AnimeSR", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        do {
            return try MLModel(contentsOf: url, configuration: config)
        } catch {
            Breadcrumbs.log("AI upscaler failed to load: \(error.localizedDescription)")
            return nil
        }
    }()

    static var isAvailable: Bool { model != nil }

    /// Cheap check for UI (does not load the model).
    static var isBundled: Bool { Bundle.main.url(forResource: "AnimeSR", withExtension: "mlmodelc") != nil }

    /// Resizes `image` to exactly `size`. Downscales natively; upscales with the model
    /// when `enhance` is on and it is needed (> 1.05x), else Lanczos.
    static func resize(_ image: UIImage, to size: CGSize, enhance: Bool) -> (UIImage, Method) {
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        if scale <= 1.05 {
            return (draw(image, size: size), .none)
        }
        // The model works at 4x and is then scaled down, so its cost is per source tile: worth it
        // for big enlargements, not for small ones (a 4K portrait at 1.24x took ~180 tiles).
        if enhance, scale >= aiMinimumScale, let model, let result = aiUpscale(image, to: size, model: model) {
            return (result, .ai)
        }
        return (lanczos(image, to: size) ?? draw(image, size: size), .lanczos)
    }

    /// "100% native" or "upscaled 1.24x" for a source of `source` pixels shown at `target`.
    static func sharpnessLabel(source: CGSize, target: CGSize, enhance: Bool) -> String {
        let scale = max(target.width / source.width, target.height / source.height)
        if scale <= 1.05 { return "100% native" }
        let factor = String(format: "%.2fx", scale)
        return enhance && isBundled && scale >= aiMinimumScale ? "upscaled \(factor), AI enhanced" : "upscaled \(factor)"
    }

    // MARK: Model

    private static func aiUpscale(_ image: UIImage, to size: CGSize, model: MLModel) -> UIImage? {
        guard let cg = image.cgImage, cg.width >= tile, cg.height >= tile else { return nil }
        let width = cg.width, height = cg.height
        let sx = size.width / CGFloat(width), sy = size.height / CGFloat(height)
        let stride = tile - 2 * overlap
        let xs = origins(length: width, stride: stride)
        let ys = origins(length: height, stride: stride)
        let ciContext = CIContext()
        var failed = false

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let output = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            for y in ys {
                for x in xs {
                    if failed { return }
                    autoreleasepool {
                        guard
                            let piece = cg.cropping(to: CGRect(x: x, y: y, width: tile, height: tile)),
                            let input = pixelBuffer(piece),
                            let result = try? model.prediction(from: MLDictionaryFeatureProvider(
                                dictionary: ["input": MLFeatureValue(pixelBuffer: input)]
                            )),
                            let buffer = result.featureValue(for: "output")?.imageBufferValue,
                            let upscaled = ciContext.createCGImage(CIImage(cvPixelBuffer: buffer), from: CGRect(
                                x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)
                            ))
                        else {
                            failed = true
                            return
                        }
                        // Keep the tile's centre; edges of the image keep their margin.
                        let left = x == 0 ? 0 : overlap
                        let top = y == 0 ? 0 : overlap
                        let right = x + tile >= width ? tile : tile - overlap
                        let bottom = y + tile >= height ? tile : tile - overlap
                        let k = modelScale
                        guard let inner = upscaled.cropping(to: CGRect(
                            x: CGFloat(left) * k, y: CGFloat(top) * k,
                            width: CGFloat(right - left) * k, height: CGFloat(bottom - top) * k
                        )) else { return }
                        let dest = CGRect(
                            x: CGFloat(x + left) * sx, y: CGFloat(y + top) * sy,
                            width: CGFloat(right - left) * sx, height: CGFloat(bottom - top) * sy
                        )
                        UIImage(cgImage: inner).draw(in: dest)
                    }
                }
            }
        }
        return failed ? nil : output
    }

    /// Tile origins covering `length`, the last one flush with the end.
    private static func origins(length: Int, stride: Int) -> [Int] {
        var list: [Int] = []
        var position = 0
        while position + tile < length {
            list.append(position)
            position += stride
        }
        list.append(max(0, length - tile))
        return list
    }

    private static func pixelBuffer(_ image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA, attrs, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    // MARK: Fallbacks

    private static func lanczos(_ image: UIImage, to size: CGSize) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let scale = size.height / input.extent.height
        let aspect = (size.width / input.extent.width) / scale
        let output = input.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale, kCIInputAspectRatioKey: aspect,
        ])
        let rect = CGRect(origin: .zero, size: size)
        guard let result = CIContext().createCGImage(output, from: rect) else { return nil }
        return UIImage(cgImage: result)
    }

    private static func draw(_ image: UIImage, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
