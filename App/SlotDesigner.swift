//
//  SlotDesigner.swift
//  GIFWidget
//
//  Designs animations on snapped widget slots (from calibration), never a free box:
//  - each slot's still is the exact screenshot pixels, so the widget is seamless with
//    the wallpaper;
//  - the effect only plays inside a painted, feathered region; outside it the widget
//    is pixel-identical to the wallpaper;
//  - several adjacent slots can share one design: the effect is rendered once on the
//    canvas covering them and cut per slot, with the same frame count and loop length.
//    Widgets play by the clock, so equal loops stay in phase across widgets.
//

import CoreImage
import SwiftUI
import UIKit

enum SlotDesigner {
    static let widgetBudget = 18 * 1024 * 1024

    /// Union of the slots, in screenshot pixels.
    static func canvasRect(_ slots: [CalibratedSlot]) -> CGRect {
        slots.map(\.rect).reduce(slots.first?.rect ?? .zero) { $0.union($1) }.integral
    }

    /// Feathered alpha mask from strokes (normalised 0...1 in the canvas), or nil for all.
    static func mask(strokes: [[CGPoint]], brush: CGFloat, feather: CGFloat, size: CGSize) -> UIImage? {
        guard strokes.contains(where: { !$0.isEmpty }) else { return nil }
        let unit = max(size.width, size.height)
        let sharp = DuoMaster.render(size: size, opaque: false) { ctx in
            let cg = ctx.cgContext
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setLineWidth(brush * unit * 2)
            for stroke in strokes where !stroke.isEmpty {
                let points = stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                if points.count == 1 {
                    let r = brush * unit
                    cg.fillEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
                } else {
                    cg.addLines(between: points)
                    cg.strokePath()
                }
            }
        }
        guard feather > 0, let input = sharp.cgImage.map(CIImage.init(cgImage:)) else { return sharp }
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: feather * unit])
            .cropped(to: input.extent)
        return CIContext().createCGImage(blurred, from: input.extent).map(UIImage.init(cgImage:))
    }

    /// Scale for effect frames so every slot's overlay fits beside its full-res still.
    static func effectScale(_ slots: [CalibratedSlot]) -> CGFloat {
        slots.map { slot -> CGFloat in
            let baseBytes = slot.rect.width * slot.rect.height * 4
            let perFrame = max(40_000, (Double(widgetBudget) - baseBytes) / Double(EffectRenderer.frameCount))
            return min(1, (perFrame / (slot.rect.width * slot.rect.height * 4)).squareRoot())
        }.min() ?? 1
    }

    /// One masked effect frame for the whole canvas (transparent outside the mask).
    static func canvasFrame(effect: WallpaperEffect, base: UIImage, size: CGSize, t: Double, mask: UIImage?) -> UIImage {
        let frame = effect.isOverlay
            ? EffectRenderer.overlayFrame(effect: effect, size: size, t: t)
            : EffectRenderer.fullFrame(effect: effect, base: base, size: size, t: t)
        return DuoMaster.render(size: size, opaque: false) { ctx in
            frame.draw(in: CGRect(origin: .zero, size: size))
            if let mask {
                mask.draw(in: CGRect(origin: .zero, size: size), blendMode: .destinationIn, alpha: 1)
            }
        }
    }

    /// Per-slot results: the exact screenshot still plus that slot's piece of each frame.
    static func render(
        screenshot: CGImage, slots: [CalibratedSlot], effect: WallpaperEffect,
        strokes: [[CGPoint]], brush: CGFloat, feather: CGFloat
    ) -> [EffectRenderer.Result] {
        let canvas = canvasRect(slots)
        guard let canvasCG = screenshot.cropping(to: canvas) else { return [] }
        let k = effectScale(slots)
        let size = CGSize(width: (canvas.width * k).rounded(), height: (canvas.height * k).rounded())
        let base = DuoMaster.render(size: size) { _ in UIImage(cgImage: canvasCG).draw(in: CGRect(origin: .zero, size: size)) }
        let maskImage = mask(strokes: strokes, brush: brush, feather: feather, size: size)

        var frames = Array(repeating: [UIImage](), count: slots.count)
        for i in 0 ..< EffectRenderer.frameCount {
            autoreleasepool {
                let frame = canvasFrame(
                    effect: effect, base: base, size: size,
                    t: Double(i) / Double(EffectRenderer.frameCount), mask: maskImage
                )
                for (index, slot) in slots.enumerated() {
                    let r = CGRect(
                        x: (slot.rect.minX - canvas.minX) * k, y: (slot.rect.minY - canvas.minY) * k,
                        width: slot.rect.width * k, height: slot.rect.height * k
                    ).integral
                    let piece = DuoMaster.render(size: r.size, opaque: false) { _ in
                        frame.draw(at: CGPoint(x: -r.minX, y: -r.minY))
                    }
                    frames[index].append(piece)
                }
            }
        }
        return slots.enumerated().compactMap { index, slot in
            guard let still = screenshot.cropping(to: slot.rect.integral) else { return nil }
            return EffectRenderer.Result(base: UIImage(cgImage: still), frames: frames[index], isOverlay: true)
        }
    }
}

struct SlotDesignView: View {
    let screenshot: UIImage
    let slots: [CalibratedSlot]
    let screenName: String

    @State private var effect: WallpaperEffect = .embers
    @State private var strokes: [[CGPoint]] = []
    @State private var brush: Double = 0.06
    @State private var feather: Double = 0.03
    @State private var painting = true
    @State private var preview: (base: UIImage, frames: [UIImage])?
    @State private var status: String?
    @State private var busy = false

    private var canvas: CGRect { SlotDesigner.canvasRect(slots) }

    private var canvasImage: UIImage? {
        screenshot.cgImage?.cropping(to: canvas).map { UIImage(cgImage: $0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(slots.count == 1 ? "One slot" : "\(slots.count) slots as one design (they play in sync)")
                    .font(.subheadline)
                if let canvasImage { editor(canvasImage) }

                Toggle("Effect everywhere in the slot\(slots.count == 1 ? "" : "s")", isOn: Binding(
                    get: { !painting }, set: { painting = !$0; if !painting { strokes = [] } }
                ))
                if painting {
                    Text("Paint where the effect should play (e.g. around the sword). The rest stays exactly the wallpaper.")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack { Text("Brush"); Slider(value: $brush, in: 0.02 ... 0.2) }
                    HStack { Text("Soft edge"); Slider(value: $feather, in: 0 ... 0.1) }
                    Button("Clear painting") { strokes = []; preview = nil }.font(.footnote)
                }

                Picker("Effect", selection: $effect) {
                    ForEach(WallpaperEffect.allCases) { Text($0.label).tag($0) }
                }

                if let preview {
                    TimelineView(.animation) { context in
                        let count = max(preview.frames.count, 1)
                        let loop = EffectRenderer.frameDuration * Double(EffectRenderer.frameCount)
                        let index = Int(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: loop) / loop * Double(count)) % count
                        ZStack {
                            Image(uiImage: preview.base).resizable()
                            if !preview.frames.isEmpty { Image(uiImage: preview.frames[index]).resizable() }
                        }
                    }
                    .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                HStack {
                    Button("Preview") { Task { await renderPreview() } }.buttonStyle(.bordered)
                    Button("Save to widget\(slots.count == 1 ? "" : "s")") { Task { await save() } }.buttonStyle(.borderedProminent)
                }
                .disabled(busy)
                if busy { ProgressView() }
                if let status { Text(status).font(.footnote) }
            }
            .padding()
        }
        .navigationTitle("Design")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: effect) { _ in preview = nil }
    }

    private func editor(_ image: UIImage) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: w, height: h)
                // Slot outlines inside the design.
                ForEach(slots) { slot in
                    let r = slot.rect
                    Rectangle().stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4]))
                        .frame(width: r.width / canvas.width * w, height: r.height / canvas.height * h)
                        .offset(x: (r.minX - canvas.minX) / canvas.width * w, y: (r.minY - canvas.minY) / canvas.height * h)
                }
                // Painted region.
                Path { path in
                    for stroke in strokes where !stroke.isEmpty {
                        path.addLines(stroke.map { CGPoint(x: $0.x * w, y: $0.y * h) })
                    }
                }
                .stroke(.red.opacity(0.45), style: StrokeStyle(lineWidth: brush * max(w, h) * 2, lineCap: .round, lineJoin: .round))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard painting else { return }
                        let point = CGPoint(x: min(max(value.location.x / w, 0), 1), y: min(max(value.location.y / h, 0), 1))
                        if value.translation == .zero || strokes.isEmpty { strokes.append([point]) } else { strokes[strokes.count - 1].append(point) }
                    }
                    .onEnded { _ in preview = nil }
            )
        }
        .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
        .frame(maxHeight: 420)
    }

    private func renderPreview() async {
        guard let cg = screenshot.cgImage?.cropping(to: canvas) else { return }
        busy = true
        defer { busy = false }
        let effect = effect, strokes = strokes, brush = CGFloat(brush), feather = CGFloat(feather)
        let canvasSize = canvas.size
        preview = await Task.detached(priority: .userInitiated) {
            let scale = min(1, 480 / max(canvasSize.width, canvasSize.height))
            let size = CGSize(width: (canvasSize.width * scale).rounded(), height: (canvasSize.height * scale).rounded())
            let base = DuoMaster.render(size: size) { _ in UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size)) }
            let mask = SlotDesigner.mask(strokes: strokes, brush: brush, feather: feather, size: size)
            let frames = (0 ..< EffectRenderer.frameCount).map { i in
                SlotDesigner.canvasFrame(effect: effect, base: base, size: size, t: Double(i) / Double(EffectRenderer.frameCount), mask: mask)
            }
            return (base, frames)
        }.value
    }

    private func save() async {
        guard let cg = screenshot.cgImage else { return }
        busy = true
        defer { busy = false }
        status = "Rendering..."
        let slots = slots, effect = effect, strokes = strokes, brush = CGFloat(brush), feather = CGFloat(feather)
        let results = await Task.detached(priority: .userInitiated) {
            SlotDesigner.render(screenshot: cg, slots: slots, effect: effect, strokes: strokes, brush: brush, feather: feather)
        }.value
        var lines: [String] = []
        for (index, result) in results.enumerated() {
            let slot = slots[index]
            let title = "\(screenName) \(slot.family) #\(index + 1)\(slots.count > 1 ? " of \(slots.count)" : "") \(effect.label)"
            lines.append(await AnimationSaver.save(result, title: title))
        }
        status = lines.joined(separator: "\n")
            + "\nPut a GIF Widget of the same size exactly where each calibration widget was; Edit Widget > Source > the saved item, Blend with wallpaper on."
    }
}
