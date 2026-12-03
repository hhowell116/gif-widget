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

// MARK: - Editor

struct AnimateForWidgetView: View {
    let image: UIImage
    let title: String
    /// Catalog wallpaper id, for the widget animation code.
    var wallpaperID: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var recipeCode: String?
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
                        .accessibilityIdentifier("animate.save")
                        .buttonStyle(.borderedProminent)
                }
                .disabled(busy)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center).accessibilityIdentifier("animate.status") }
                if let recipeCode { RecipeCodeView(code: recipeCode) }
                Text("Then: long-press the widget > Edit Widget and paste the code, or pick it under Source.")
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
            var crop = UIImage(cgImage: cg)
            // Small region of the wallpaper: AI-upscale it to the widget's pixels first.
            let target = size.pixels
            if save, crop.size.width < target.width * 0.95 {
                // Plain scaling here: AI upscaling is only used for Home wallpaper saves.
                crop = Upscaler.resize(crop, to: CGSize(width: target.width.rounded(), height: (target.width / crop.size.width * crop.size.height).rounded()), enhance: false).0
            }
            return EffectRenderer.render(crop: crop, effect: effect, widget: size, preview: !save)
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
        if let wallpaperID {
            let crop = CGRect(
                x: rect.minX / image.size.width, y: rect.minY / image.size.height,
                width: rect.width / image.size.width, height: rect.height / image.size.height
            )
            recipeCode = AnimationRecipe(wallpaperID: wallpaperID, master: .original, effect: effect, crop: crop).code
        }
        status = await AnimationSaver.save(result, title: "\(title) \(effect.label) \(size.label)")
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
