//
//  Calibration.swift
//  GIFWidget
//
//  Exact widget alignment, the way transparent-widget apps do it:
//  1. The user places "GIF Widget Calibration" widgets (solid magenta) where the
//     animations should go and screenshots the Home Screen.
//  2. The app finds the magenta areas: each one is a widget's exact pixel rectangle.
//     Slots are stored per screen and orientation (the screenshot's pixel size).
//  3. The user screenshots the same page with the widgets removed; each slot is cut
//     from that screenshot, so it is exactly what the Home Screen shows there,
//     including the wallpaper zoom, offset and dimming iOS applied.
//  4. One animation can hold a variant per screen/orientation; the widget picks the
//     variant matching its size.
//

import PhotosUI
import SwiftUI
import UIKit

struct CalibratedSlot: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Widget rectangle in screenshot pixels.
    var rect: CGRect
    var family: String

    var size: WidgetSize { WidgetSize(rawValue: family) ?? .small }
}

/// Calibrations by screen: key "<width>x<height>" of the screenshot.
enum CalibrationStore {
    private static let key = "calibrations"

    static func key(for size: CGSize) -> String { "\(Int(size.width))x\(Int(size.height))" }

    static func all() -> [String: [CalibratedSlot]] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([String: [CalibratedSlot]].self, from: data) else { return [:] }
        return value
    }

    static func save(_ slots: [CalibratedSlot], for size: CGSize) {
        var value = all()
        value[key(for: size)] = slots
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func screenName(_ key: String) -> String {
        let parts = key.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return key }
        let kind = HomeScreenKind.detect(CGSize(width: parts[0], height: parts[1]))
        return kind == .other ? key : "\(kind.label) (\(key))"
    }
}

enum CalibrationDetector {
    /// Magenta (as drawn by the calibration widget), with room for dimming and colour management.
    private static func isMarker(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool {
        r > 170 && b > 170 && g < 110 && abs(Int(r) - Int(b)) < 70
    }

    /// Widget rectangles (screenshot pixels), sorted top-left to bottom-right.
    static func detect(_ image: CGImage) -> [CalibratedSlot] {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        func marker(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return isMarker(pixels[i], pixels[i + 1], pixels[i + 2])
        }

        // Connected components on a half-resolution mask.
        let step = 2
        let mw = width / step, mh = height / step
        var mask = [Bool](repeating: false, count: mw * mh)
        for y in 0 ..< mh { for x in 0 ..< mw { mask[y * mw + x] = marker(x * step, y * step) } }
        var seen = [Bool](repeating: false, count: mw * mh)
        var boxes: [CGRect] = []
        for start in 0 ..< mask.count where mask[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var minX = mw, minY = mh, maxX = 0, maxY = 0, count = 0
            while let index = stack.popLast() {
                let x = index % mw, y = index / mw
                count += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < mw, ny < mh else { continue }
                    let n = ny * mw + nx
                    if mask[n] && !seen[n] { seen[n] = true; stack.append(n) }
                }
            }
            // A widget is at least ~1/12 of the screen wide.
            if count > (mw / 12) * (mw / 12) / 2 {
                boxes.append(CGRect(x: minX * step, y: minY * step, width: (maxX - minX + 1) * step, height: (maxY - minY + 1) * step))
            }
        }

        // Refine each edge at full resolution: the outermost line that is mostly marker
        // (rounded corners and the label make lines partly non-marker, hence 30 %).
        func refined(_ box: CGRect) -> CGRect {
            let x0 = Int(box.minX), x1 = Int(box.maxX) - 1, y0 = Int(box.minY), y1 = Int(box.maxY) - 1
            func columnShare(_ x: Int) -> Double {
                guard x >= 0, x < width else { return 0 }
                var hits = 0
                for y in y0 ... y1 where marker(x, y) { hits += 1 }
                return Double(hits) / Double(y1 - y0 + 1)
            }
            func rowShare(_ y: Int) -> Double {
                guard y >= 0, y < height else { return 0 }
                var hits = 0
                for x in x0 ... x1 where marker(x, y) { hits += 1 }
                return Double(hits) / Double(x1 - x0 + 1)
            }
            var left = x0, right = x1, top = y0, bottom = y1
            while columnShare(left - 1) > 0.3 { left -= 1 }
            while columnShare(left) < 0.3 && left < right { left += 1 }
            while columnShare(right + 1) > 0.3 { right += 1 }
            while columnShare(right) < 0.3 && right > left { right -= 1 }
            while rowShare(top - 1) > 0.3 { top -= 1 }
            while rowShare(top) < 0.3 && top < bottom { top += 1 }
            while rowShare(bottom + 1) > 0.3 { bottom += 1 }
            while rowShare(bottom) < 0.3 && bottom > top { bottom -= 1 }
            return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        }

        let rects: [CGRect] = boxes.map(refined).sorted { (a: CGRect, b: CGRect) -> Bool in
            let sameRow: Bool = abs(a.minY - b.minY) <= 20
            return sameRow ? a.minX < b.minX : a.minY < b.minY
        }
        // Size class: wide ones are medium; of the square-ish ones, the big ones are large.
        let squareAreas: [CGFloat] = rects
            .filter { (r: CGRect) -> Bool in r.width / r.height < 1.6 }
            .map { (r: CGRect) -> CGFloat in r.width * r.height }
        let smallest = squareAreas.min() ?? 0
        return rects.map { rect in
            let family: WidgetSize
            if rect.width / rect.height >= 1.6 {
                family = .medium
            } else if smallest > 0, rect.width * rect.height > smallest * 2.5 {
                family = .large
            } else if squareAreas.count == 1, rect.width > CGFloat(width) * 0.6 {
                family = .large
            } else {
                family = .small
            }
            return CalibratedSlot(rect: rect, family: family.rawValue)
        }
    }
}

struct CalibrateHomeView: View {
    @State private var calibrations = CalibrationStore.all()
    @State private var calibrationPick: PhotosPickerItem?
    @State private var emptyPick: PhotosPickerItem?
    @State private var lastDetected: (key: String, image: UIImage, slots: [CalibratedSlot])?
    @State private var empty: UIImage?
    /// Empty screenshots imported this session, by screen key.
    @State private var empties: [String: UIImage] = [:]
    @State private var selectedSlots = Set<UUID>()
    @State private var effect: WallpaperEffect = .embers
    @State private var combine = true
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Before you start").font(.headline)
                Text("Turn off Perspective Zoom and Home Screen dimming/blur for your wallpaper (Settings > Wallpaper). Don't move the widgets after calibrating. Calibrate each screen and orientation you use (folded, unfolded portrait, unfolded landscape).")
                    .font(.footnote).foregroundStyle(.secondary)

                Text("1. Place calibration widgets").font(.headline)
                Text("Long-press the Home Screen > + > GIF Widget > \"GIF Widget Calibration\". Put one (small, medium or large) everywhere you want an animation. Then take a screenshot.")
                    .font(.footnote)
                PhotosPicker(selection: $calibrationPick, matching: .images) {
                    Label("Import screenshot with calibration widgets", systemImage: "viewfinder")
                }
                .buttonStyle(.bordered)

                if let detected = lastDetected {
                    overlay(detected.image, slots: detected.slots)
                    Text("Found \(detected.slots.count) widget\(detected.slots.count == 1 ? "" : "s") on \(CalibrationStore.screenName(detected.key)).")
                        .font(.footnote)
                }

                if !calibrations.isEmpty {
                    Text("Calibrated screens").font(.subheadline.bold())
                    ForEach(calibrations.keys.sorted(), id: \.self) { key in
                        Text("• \(CalibrationStore.screenName(key)): \(calibrations[key]?.map { $0.family }.joined(separator: ", ") ?? "")")
                            .font(.footnote)
                    }
                }

                Text("2. Screenshot the same page without them").font(.headline)
                Text("Remove the calibration widgets (or long-press so the page is empty) and take another screenshot of the same page. Repeat for each calibrated screen.")
                    .font(.footnote)
                PhotosPicker(selection: $emptyPick, matching: .images) {
                    Label("Import screenshot without widgets", systemImage: "photo")
                }
                .buttonStyle(.bordered)
                .disabled(calibrations.isEmpty)

                if let empty {
                    let key = CalibrationStore.key(for: empty.size)
                    if let slots = calibrations[key] {
                        overlay(empty, slots: slots)
                        Text("\(CalibrationStore.screenName(key)): \(slots.count) slot\(slots.count == 1 ? "" : "s").").font(.footnote)

                        Text("3. Design").font(.headline)
                        Text("Pick one slot, or several next to each other to design across them (they animate in sync). You can paint where the effect plays.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                            Toggle("\(index + 1). \(slot.family) at \(Int(slot.rect.minX)),\(Int(slot.rect.minY))", isOn: Binding(
                                get: { selectedSlots.contains(slot.id) },
                                set: { on in if on { selectedSlots.insert(slot.id) } else { selectedSlots.remove(slot.id) } }
                            ))
                            .font(.subheadline)
                        }
                        NavigationLink {
                            SlotDesignView(
                                screenshot: empty,
                                slots: slots.filter { selectedSlots.contains($0.id) },
                                screenName: CalibrationStore.screenName(key)
                            )
                        } label: {
                            Label("Design selected (\(selectedSlots.count))", systemImage: "paintbrush.pointed")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(slots.filter { selectedSlots.contains($0.id) }.isEmpty)

                        Text("Or quickly: the same effect over every slot, one widget each").font(.subheadline.bold())
                        Picker("Effect", selection: $effect) {
                            ForEach(WallpaperEffect.allCases) { Text($0.label).tag($0) }
                        }
                        Toggle("Also add the same slot from other screens imported this session (same order)", isOn: $combine)
                            .font(.footnote)
                        Button {
                            Task { await generate(key: key, image: empty) }
                        } label: {
                            Label("Generate \(slots.count)", systemImage: "sparkles").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                    } else {
                        Text("This screenshot is \(key) px; no calibration for that screen/orientation yet. Calibrate it first.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }

                if busy { ProgressView() }
                if let status { Text(status).font(.footnote) }
            }
            .padding()
        }
        .navigationTitle("Exact (calibrated)")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: calibrationPick) { item in
            guard let item else { return }
            Task {
                if let image = await load(item), let cg = image.cgImage {
                    busy = true
                    let slots = await Task.detached(priority: .userInitiated) { CalibrationDetector.detect(cg) }.value
                    busy = false
                    let key = CalibrationStore.key(for: image.size)
                    if slots.isEmpty {
                        status = "No calibration widgets found. Make sure they show magenta (not tinted) and the screenshot is of the Home Screen."
                    } else {
                        CalibrationStore.save(slots, for: image.size)
                        calibrations = CalibrationStore.all()
                        status = nil
                    }
                    lastDetected = (key, image, slots)
                }
                calibrationPick = nil
            }
        }
        .onChange(of: emptyPick) { item in
            guard let item else { return }
            Task {
                empty = await load(item)
                if let empty { empties[CalibrationStore.key(for: empty.size)] = empty }
                emptyPick = nil
            }
        }
    }

    private func load(_ item: PhotosPickerItem) async -> UIImage? {
        guard let data = try? await item.loadTransferable(type: Data.self), let cg = UIImage(data: data)?.cgImage else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    private func overlay(_ image: UIImage, slots: [CalibratedSlot]) -> some View {
        GeometryReader { geo in
            let k = geo.size.width / image.size.width
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: geo.size.width, height: geo.size.height)
                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                    Rectangle()
                        .stroke(.yellow, lineWidth: 2)
                        .overlay(Text("\(index + 1) \(slot.family)").font(.caption2.bold()).foregroundStyle(.yellow))
                        .frame(width: slot.rect.width * k, height: slot.rect.height * k)
                        .offset(x: slot.rect.minX * k, y: slot.rect.minY * k)
                }
            }
        }
        .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
        .frame(maxHeight: 420)
    }

    private func generate(key: String, image: UIImage) async {
        guard let cg = image.cgImage, let slots = calibrations[key] else { return }
        busy = true
        defer { busy = false }
        var lines: [String] = []
        for (index, slot) in slots.enumerated() {
            status = "Rendering \(index + 1) of \(slots.count)..."
            let rect = slot.rect.integral
            let effect = effect
            guard let piece = cg.cropping(to: rect) else { continue }
            // The crop is exactly the widget's pixels on this screen, so no scaling at all.
            var variants: [(CGSize, EffectRenderer.Result)] = []
            let main = await Task.detached(priority: .userInitiated) {
                EffectRenderer.render(crop: UIImage(cgImage: piece), effect: effect, target: rect.size, preview: false)
            }.value
            variants.append((rect.size, main))
            if combine {
                // Same-order slot on other calibrated screens whose empty screenshot was
                // imported in this session: crop it from that screen's own screenshot.
                for (otherKey, otherSlots) in calibrations where otherKey != key && index < otherSlots.count {
                    let other = otherSlots[index]
                    guard other.family == slot.family,
                          let otherImage = empties[otherKey]?.cgImage,
                          let otherPiece = otherImage.cropping(to: other.rect.integral) else { continue }
                    let size = other.rect.integral.size
                    let rendered = await Task.detached(priority: .userInitiated) {
                        EffectRenderer.render(crop: UIImage(cgImage: otherPiece), effect: effect, target: size, preview: false)
                    }.value
                    variants.append((size, rendered))
                }
            }
            let title = "\(CalibrationStore.screenName(key)) \(slot.family) #\(index + 1) \(effect.label)"
            lines.append(await AnimationSaver.saveVariants(variants, title: title))
        }
        status = lines.joined(separator: "\n") + "\nPut a GIF Widget of the same size exactly where each calibration widget was; Edit Widget > Source > the saved item, Blend with wallpaper on."
    }
}
