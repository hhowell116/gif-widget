//
//  WallpaperAnimator.swift
//  GIFWidget
//
//  "Animate for widget": crop the part of a Home Screen wallpaper that sits
//  behind a widget, add a looping effect made on the phone from the still art,
//  and save it to My GIFs so the widget makes that patch of wallpaper move.
//
//  Particle-style effects (embers, rain, snow, lightning, smoke) are saved as a
//  full-resolution still plus small transparent overlay frames, which keeps the
//  art sharp within the widget's memory budget. Effects that change the whole
//  picture (drift, glow, glitch) are saved as full frames.
//

import CoreImage
import SwiftUI
import UIKit
import WidgetKit

enum WidgetSize: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// Widget size in points on a large iPhone; the widget scales frames to its real size.
    var points: CGSize {
        switch self {
        case .small: return CGSize(width: 170, height: 170)
        case .medium: return CGSize(width: 364, height: 170)
        case .large: return CGSize(width: 364, height: 382)
        }
    }

    var aspect: CGFloat { points.width / points.height }

    /// Pixels to render for. 1.5x headroom for the iPhone Duo's larger unfolded widgets.
    var pixels: CGSize {
        let px = FramePlan.widgetPixels(points: points)
        return CGSize(width: px.width * 1.5, height: px.height * 1.5)
    }
}

enum WallpaperEffect: String, CaseIterable, Identifiable {
    case embers, rain, snow, lightning, smoke, glow, drift, glitch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .embers: return "Embers"
        case .rain: return "Rain"
        case .snow: return "Snow / ash"
        case .lightning: return "Lightning flash"
        case .smoke: return "Ink / smoke"
        case .glow: return "Glow pulse"
        case .drift: return "Slow drift (Ken Burns)"
        case .glitch: return "Glitch / RGB split"
        }
    }

    /// Drawn as transparent frames over the still.
    var isOverlay: Bool {
        switch self {
        case .embers, .rain, .snow, .lightning, .smoke: return true
        case .glow, .drift, .glitch: return false
        }
    }
}

// MARK: - Rendering

enum EffectRenderer {
    static let frameCount = 48
    static let frameDuration = 1.0 / 20 // 2.4 s loop at 20 fps
    static let memoryBudget = 18 * 1024 * 1024

    struct Result {
        var base: UIImage
        /// Overlay frames (transparent) or full frames, depending on the effect.
        var frames: [UIImage]
        var isOverlay: Bool
    }

    /// `crop` is the cropped wallpaper region at its full source resolution.
    static func render(crop: UIImage, effect: WallpaperEffect, widget: WidgetSize, preview: Bool) -> Result {
        render(crop: crop, effect: effect, target: widget.pixels, preview: preview)
    }

    /// `target`: pixels to fill. For a screenshot crop this is the crop itself (1:1 with the screen).
    static func render(crop: UIImage, effect: WallpaperEffect, target: CGSize, preview: Bool) -> Result {
        // Base: fill the widget, never above the source crop.
        let baseScale = min(1, max(target.width / crop.size.width, target.height / crop.size.height))
        var baseSize = CGSize(width: crop.size.width * baseScale, height: crop.size.height * baseScale)
        if preview { baseSize = CGSize(width: baseSize.width / 3, height: baseSize.height / 3) }
        baseSize = CGSize(width: baseSize.width.rounded(), height: baseSize.height.rounded())
        let base = draw(size: baseSize, opaque: true) { _ in crop.draw(in: CGRect(origin: .zero, size: baseSize)) }

        if effect.isOverlay {
            // Overlay frames share what the base leaves of the budget.
            let baseBytes = baseSize.width * baseSize.height * 4
            let perFrame = max(40_000, (Double(memoryBudget) - baseBytes) / Double(frameCount) / 4)
            let scale = min(1, (perFrame / (baseSize.width * baseSize.height)).squareRoot())
            let size = CGSize(width: (baseSize.width * scale).rounded(), height: (baseSize.height * scale).rounded())
            let frames = (0 ..< frameCount).map { i in
                overlayFrame(effect: effect, size: size, t: Double(i) / Double(frameCount))
            }
            return Result(base: base, frames: frames, isOverlay: true)
        }

        let plan = FramePlan.make(
            source: baseSize, sourceFrames: frameCount, widget: preview ? baseSize : target,
            maxFrames: frameCount, memoryBudget: memoryBudget, minFrames: frameCount // smooth first
        )
        let frames = (0 ..< plan.count).map { i in
            fullFrame(effect: effect, base: base, size: plan.size, t: Double(i) / Double(plan.count))
        }
        return Result(base: base, frames: frames, isOverlay: false)
    }

    /// Saves to My GIFs (App Group). Returns the new item.
    static func save(_ result: Result, title: String) throws -> LibraryItem {
        let duration = frameDuration * Double(frameCount) / Double(max(result.frames.count, 1))
        let (item, folder) = try LibraryStore.create(
            title: title, kind: result.isOverlay ? .overlay : .frames, frameDuration: duration
        )
        do {
            if result.isOverlay {
                try result.base.jpegData(compressionQuality: 0.92)?.write(to: folder.appendingPathComponent("base.jpg"))
                for (i, frame) in result.frames.enumerated() {
                    try frame.pngData()?.write(to: folder.appendingPathComponent(String(format: "%03d.png", i)))
                }
            } else {
                for (i, frame) in result.frames.enumerated() {
                    try frame.jpegData(compressionQuality: 0.9)?.write(to: folder.appendingPathComponent(String(format: "%03d.jpg", i)))
                }
            }
        } catch {
            LibraryStore.delete(id: item.id)
            throw error
        }
        WidgetCenter.shared.reloadAllTimelines()
        return item
    }

    // MARK: Overlay effects (transparent, seamless: everything moves a whole number of cycles per loop)

    private struct Particle {
        var x, y, size, phase: Double
        var cycles: Double // whole number of passes per loop
    }

    private static func particles(_ count: Int, seed: UInt64, maxCycles: Int) -> [Particle] {
        var rng = SeededRandom(seed: seed)
        return (0 ..< count).map { _ in
            Particle(
                x: rng.next(), y: rng.next(), size: rng.next(), phase: rng.next(),
                cycles: Double(1 + Int(rng.next() * Double(maxCycles)))
            )
        }
    }

    private static func frac(_ v: Double) -> Double { v - v.rounded(.down) }

    private static func overlayFrame(effect: WallpaperEffect, size: CGSize, t: Double) -> UIImage {
        let w = size.width, h = size.height
        let unit = max(w, h) / 400 // 1 at 400 px
        return draw(size: size, opaque: false) { ctx in
            let cg = ctx.cgContext
            switch effect {
            case .embers:
                for p in particles(46, seed: 7, maxCycles: 1) {
                    let y = (1 - frac(p.y + t * p.cycles)) * (h + 20 * unit) - 10 * unit
                    let x = p.x * w + sin(2 * .pi * (t * p.cycles + p.phase)) * w * 0.03
                    let r = (1.2 + 2.6 * p.size) * unit
                    let flicker = 0.55 + 0.45 * sin(2 * .pi * (t * 3 + p.phase))
                    let colour = UIColor(red: 1, green: 0.35 + 0.35 * p.size, blue: 0.08, alpha: 1)
                    glowDot(cg, at: CGPoint(x: x, y: y), radius: r, colour: colour, alpha: flicker)
                }
            case .rain:
                cg.setLineCap(.round)
                for p in particles(90, seed: 11, maxCycles: 3) {
                    let length = (0.05 + 0.04 * p.size) * h
                    let y = frac(p.y + t * (p.cycles + 1)) * (h + length) - length
                    let x = p.x * w
                    cg.setStrokeColor(UIColor.white.withAlphaComponent(0.25 + 0.2 * p.size).cgColor)
                    cg.setLineWidth((0.8 + 0.8 * p.size) * unit)
                    cg.move(to: CGPoint(x: x, y: y))
                    cg.addLine(to: CGPoint(x: x - 0.12 * length, y: y + length))
                    cg.strokePath()
                }
            case .snow:
                for p in particles(70, seed: 5, maxCycles: 1) {
                    let y = frac(p.y + t * p.cycles) * (h + 10 * unit) - 5 * unit
                    let x = p.x * w + sin(2 * .pi * (t * 2 + p.phase)) * w * 0.04
                    let r = (0.8 + 2.2 * p.size) * unit
                    glowDot(cg, at: CGPoint(x: x, y: y), radius: r, colour: UIColor(white: 0.92, alpha: 1), alpha: 0.75)
                }
            case .lightning:
                // Double flash near the start of each loop, then dark.
                let flash = max(0, 1 - abs(t - 0.10) / 0.04) + 0.7 * max(0, 1 - abs(t - 0.20) / 0.04)
                if flash > 0 {
                    cg.setFillColor(UIColor(red: 0.85, green: 0.9, blue: 1, alpha: 0.45 * flash).cgColor)
                    cg.fill(CGRect(origin: .zero, size: size))
                }
                if flash > 0.3 {
                    var rng = SeededRandom(seed: 3)
                    var point = CGPoint(x: (0.3 + 0.4 * rng.next()) * w, y: 0)
                    let path = CGMutablePath()
                    path.move(to: point)
                    while point.y < h * 0.75 {
                        point = CGPoint(x: point.x + (rng.next() - 0.5) * 0.12 * w, y: point.y + (0.04 + 0.05 * rng.next()) * h)
                        path.addLine(to: point)
                    }
                    cg.setShadow(offset: .zero, blur: 8 * unit, color: UIColor.white.cgColor)
                    cg.setStrokeColor(UIColor.white.withAlphaComponent(min(1, flash)).cgColor)
                    cg.setLineWidth(2 * unit)
                    cg.addPath(path)
                    cg.strokePath()
                }
            case .smoke:
                for p in particles(9, seed: 21, maxCycles: 1) {
                    let x = p.x * w + cos(2 * .pi * (t + p.phase)) * 0.08 * w
                    let y = p.y * h + sin(2 * .pi * (t + p.phase)) * 0.06 * h
                    let r = (0.18 + 0.15 * p.size) * max(w, h) * (1 + 0.1 * sin(2 * .pi * (t * 2 + p.phase)))
                    softBlob(cg, at: CGPoint(x: x, y: y), radius: r, colour: UIColor(white: 0.02, alpha: 1), alpha: 0.32)
                }
            case .glow, .drift, .glitch:
                break
            }
        }
    }

    private static func glowDot(_ cg: CGContext, at point: CGPoint, radius: CGFloat, colour: UIColor, alpha: Double) {
        softBlob(cg, at: point, radius: radius * 3.5, colour: colour, alpha: 0.35 * alpha)
        cg.setFillColor(colour.withAlphaComponent(alpha).cgColor)
        cg.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func softBlob(_ cg: CGContext, at point: CGPoint, radius: CGFloat, colour: UIColor, alpha: Double) {
        let colours = [colour.withAlphaComponent(alpha).cgColor, colour.withAlphaComponent(0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) else { return }
        cg.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
    }

    // MARK: Full-frame effects

    private static let ciContext = CIContext()

    private static func fullFrame(effect: WallpaperEffect, base: UIImage, size: CGSize, t: Double) -> UIImage {
        switch effect {
        case .drift:
            // Zoomed in 8 %, the view travels a small circle once per loop.
            return draw(size: size, opaque: true) { _ in
                let zoom = 1.08
                let drawn = CGSize(width: size.width * zoom, height: size.height * zoom)
                let dx = cos(2 * .pi * t) * size.width * 0.03
                let dy = sin(2 * .pi * t) * size.height * 0.03
                base.draw(in: CGRect(
                    x: (size.width - drawn.width) / 2 + dx, y: (size.height - drawn.height) / 2 + dy,
                    width: drawn.width, height: drawn.height
                ))
            }
        case .glow:
            let scaled = draw(size: size, opaque: true) { _ in base.draw(in: CGRect(origin: .zero, size: size)) }
            guard let input = scaled.cgImage.map(CIImage.init(cgImage:)) else { return scaled }
            let bloom = input.applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: max(size.width, size.height) / 30, kCIInputIntensityKey: 1.2,
            ]).cropped(to: input.extent)
            let amount = 0.5 - 0.5 * cos(2 * .pi * t)
            let mixed = input.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: bloom, kCIInputTimeKey: amount,
            ]).cropped(to: input.extent)
            return ciContext.createCGImage(mixed, from: input.extent).map(UIImage.init(cgImage:)) ?? scaled
        case .glitch:
            // Clean most of the time; a few frames split RGB and shear bands.
            var rng = SeededRandom(seed: UInt64(t * 1000) + 99)
            let glitching = [0.2, 0.23, 0.6, 0.63, 0.66].contains { abs($0 - t) < 0.015 }
            let scaled = draw(size: size, opaque: true) { _ in base.draw(in: CGRect(origin: .zero, size: size)) }
            guard glitching, let input = scaled.cgImage.map(CIImage.init(cgImage:)) else { return scaled }
            let shift = size.width * 0.015
            func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, dx: CGFloat) -> CIImage {
                input.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ]).transformed(by: CGAffineTransform(translationX: dx, y: 0))
            }
            let split = channel(1, 0, 0, dx: -shift)
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 1, 0, dx: 0)])
                .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: channel(0, 0, 1, dx: shift)])
                .cropped(to: input.extent)
            guard let splitImage = ciContext.createCGImage(split, from: input.extent).map(UIImage.init(cgImage:)) else { return scaled }
            return draw(size: size, opaque: true) { ctx in
                splitImage.draw(in: CGRect(origin: .zero, size: size))
                for _ in 0 ..< 4 {
                    let bandY = rng.next() * size.height
                    let bandH = (0.02 + 0.05 * rng.next()) * size.height
                    let dx = (rng.next() - 0.5) * size.width * 0.08
                    ctx.cgContext.saveGState()
                    ctx.cgContext.clip(to: CGRect(x: 0, y: bandY, width: size.width, height: bandH))
                    splitImage.draw(in: CGRect(x: dx, y: 0, width: size.width, height: size.height))
                    ctx.cgContext.restoreGState()
                }
            }
        case .embers, .rain, .snow, .lightning, .smoke:
            return base
        }
    }

    private static func draw(size: CGSize, opaque: Bool, _ actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image(actions: actions)
    }
}

/// Deterministic random numbers (SplitMix64), so every frame sees the same particles.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> Double {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
}

// MARK: - Editor

struct AnimateForWidgetView: View {
    let image: UIImage
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var size: WidgetSize = .small
    @State private var effect: WallpaperEffect = .embers
    /// Crop centre (0...1 of the image) and width as a fraction of the largest crop.
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var zoom: Double = 0.5
    @State private var dragStart: CGPoint?
    @State private var preview: EffectRenderer.Result?
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Widget size", selection: $size) {
                    ForEach(WidgetSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                cropper
                    .frame(maxHeight: 420)

                HStack {
                    Image(systemName: "minus.magnifyingglass")
                    Slider(value: $zoom, in: 0.15 ... 1)
                    Image(systemName: "plus.magnifyingglass")
                }
                Text("Drag the box over the part of the wallpaper that sits behind the widget.")
                    .font(.footnote).foregroundStyle(.secondary)

                Picker("Effect", selection: $effect) {
                    ForEach(WallpaperEffect.allCases) { Text($0.label).tag($0) }
                }

                if let preview {
                    PreviewPlayer(result: preview)
                        .aspectRatio(size.aspect, contentMode: .fit)
                        .frame(maxWidth: 320)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                HStack {
                    Button("Preview") { Task { await run(save: false) } }
                        .buttonStyle(.bordered)
                    Button("Save to My GIFs") { Task { await run(save: true) } }
                        .buttonStyle(.borderedProminent)
                }
                .disabled(busy)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center) }
                Text("Then: long-press the widget > Edit Widget > Source, and pick it under My GIFs.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("Animate for widget")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: size) { _ in preview = nil }
        .onChange(of: effect) { _ in preview = nil }
    }

    /// Crop rectangle in image pixels.
    private var cropRect: CGRect {
        let iw = image.size.width, ih = image.size.height
        var maxW = iw, maxH = iw / size.aspect
        if maxH > ih { maxH = ih; maxW = ih * size.aspect }
        let w = maxW * zoom, h = maxH * zoom
        let x = min(max(center.x * iw - w / 2, 0), iw - w)
        let y = min(max(center.y * ih - h / 2, 0), ih - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private var cropper: some View {
        GeometryReader { geo in
            let fit = min(geo.size.width / image.size.width, geo.size.height / image.size.height)
            let shown = CGSize(width: image.size.width * fit, height: image.size.height * fit)
            let origin = CGPoint(x: (geo.size.width - shown.width) / 2, y: (geo.size.height - shown.height) / 2)
            let rect = cropRect
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: shown.width, height: shown.height)
                    .offset(x: origin.x, y: origin.y)
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.yellow, lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.yellow.opacity(0.12)))
                    .frame(width: rect.width * fit, height: rect.height * fit)
                    .offset(x: origin.x + rect.minX * fit, y: origin.y + rect.minY * fit)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let start = dragStart ?? center
                        if dragStart == nil { dragStart = center }
                        center = CGPoint(
                            x: min(max(start.x + value.translation.width / shown.width, 0), 1),
                            y: min(max(start.y + value.translation.height / shown.height, 0), 1)
                        )
                        preview = nil
                    }
                    .onEnded { _ in dragStart = nil }
            )
        }
        .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
    }

    private func run(save: Bool) async {
        busy = true
        defer { busy = false }
        status = save ? "Rendering frames..." : "Rendering preview..."
        let rect = cropRect
        let image = image, effect = effect, size = size
        let result: EffectRenderer.Result? = await Task.detached(priority: .userInitiated) {
            guard let cg = image.cgImage?.cropping(to: rect.integral) else { return nil }
            return EffectRenderer.render(crop: UIImage(cgImage: cg), effect: effect, widget: size, preview: !save)
        }.value
        guard let result else {
            status = "Could not crop the image."
            return
        }
        preview = result
        guard save else {
            status = nil
            return
        }
        do {
            let item = try EffectRenderer.save(result, title: "\(title) \(effect.label) \(size.label)")
            let px = result.frames.first.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "?"
            status = "Saved \"\(item.title)\" to My GIFs ✓ (\(result.frames.count) frames, \(px)"
                + (result.isOverlay ? " over a \(Int(result.base.size.width))x\(Int(result.base.size.height)) still)" : ")")
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }
}

/// Plays a render result in the app (TimelineView; the widget uses the clock-hand effect).
struct PreviewPlayer: View {
    let result: EffectRenderer.Result

    var body: some View {
        TimelineView(.animation) { context in
            let count = max(result.frames.count, 1)
            let loop = EffectRenderer.frameDuration * Double(EffectRenderer.frameCount)
            let index = Int(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: loop) / loop * Double(count)) % count
            ZStack {
                if result.isOverlay {
                    Image(uiImage: result.base).resizable().scaledToFill()
                }
                if !result.frames.isEmpty {
                    Image(uiImage: result.frames[index]).resizable().scaledToFill()
                }
            }
        }
    }
}
