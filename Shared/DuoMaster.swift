//
//  DuoMaster.swift
//  Shared by the app and the widget extension.
//
//  iPhone Duo screens and the square "Save for Duo" master. The unfolded inner
//  screen can be held portrait or landscape, and the folded outer screen is
//  portrait, so one square master (like iPad's square wallpapers) with the art
//  centred gives a good crop for all three. iOS fills each screen with a centred
//  crop of it, which is what `screenRect(_:in:)` models.
//

import CoreImage
import UIKit

enum DuoScreen {
    /// Inner screen, unfolded, landscape.
    static let inner = CGSize(width: 2670, height: 1878)
    /// Inner screen, unfolded, portrait.
    static let innerPortrait = CGSize(width: 1878, height: 2670)
    /// Outer screen, folded (portrait).
    static let outer = CGSize(width: 1398, height: 2034)
    /// Square master that covers all three.
    static let squareSide: CGFloat = 2670

    static var innerAspect: CGFloat { inner.width / inner.height }
    static var outerAspect: CGFloat { outer.width / outer.height }
}

enum DuoMaster {
    /// Square master of side `side`: square art is centre-cropped; other art is shown
    /// whole in the middle over a blurred, darkened fill of itself.
    static func square(_ image: UIImage, side: CGFloat) -> UIImage {
        let size = CGSize(width: side, height: side)
        let aspect = image.size.width / max(image.size.height, 1)
        if abs(aspect - 1) < 0.06 {
            return render(size: size) { _ in image.draw(in: fillRect(for: image.size, in: size)) }
        }
        let background = blurred(image)
        return render(size: size) { context in
            if let background { background.draw(in: fillRect(for: background.size, in: size)) }
            UIColor.black.withAlphaComponent(0.25).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: fitRect(for: image.size, in: size))
        }
    }

    /// The part of a wallpaper (`master` pixel size) that iOS shows on a screen of
    /// `screen` pixels when it fills the screen with a centred crop. Returns the
    /// master region (normalised 0...1) under `screenRect` (normalised on the screen).
    static func masterRect(forScreenRect screenRect: CGRect, screen: CGSize, master: CGSize) -> CGRect {
        let scale = max(screen.width / master.width, screen.height / master.height)
        let offset = CGPoint(x: (screen.width - master.width * scale) / 2, y: (screen.height - master.height * scale) / 2)
        let px = CGRect(
            x: screenRect.minX * screen.width, y: screenRect.minY * screen.height,
            width: screenRect.width * screen.width, height: screenRect.height * screen.height
        )
        return CGRect(
            x: (px.minX - offset.x) / scale / master.width,
            y: (px.minY - offset.y) / scale / master.height,
            width: px.width / scale / master.width,
            height: px.height / scale / master.height
        )
    }

    static func fillRect(for source: CGSize, in size: CGSize) -> CGRect {
        let scale = max(size.width / source.width, size.height / source.height)
        let drawn = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(origin: CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2), size: drawn)
    }

    static func fitRect(for source: CGSize, in size: CGSize) -> CGRect {
        let scale = min(size.width / source.width, size.height / source.height)
        let drawn = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(origin: CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2), size: drawn)
    }

    static func render(size: CGSize, opaque: Bool = true, _ draw: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image(actions: draw)
    }

    /// Blur a small copy: cheaper, and the blur hides the low resolution.
    private static func blurred(_ image: UIImage) -> UIImage? {
        let smallSize = CGSize(width: 480, height: 480)
        let small = render(size: smallSize) { _ in image.draw(in: fillRect(for: image.size, in: smallSize)) }
        guard let input = small.cgImage.map(CIImage.init(cgImage:)) else { return nil }
        let output = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 10])
            .cropped(to: input.extent)
        guard let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
