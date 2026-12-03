//
//  HomeAligner.swift
//  GIFWidget
//
//  "Animate my Home Screen": the user imports a screenshot of an empty Home
//  Screen page, lines a widget grid up with it, picks widget slots, and the app
//  animates exactly the screenshot pixels behind each slot. Because the crop comes
//  from the screenshot (the wallpaper as iOS actually scaled and placed it), the
//  widget matches the wallpaper around it pixel for pixel.
//
//  iOS doesn't publish Home Screen grid metrics (and the iPhone Duo's are its own),
//  so the grid is a model the user calibrates: grid rectangle, columns, rows and
//  the gap between widgets. Calibration is saved per screen.
//

import PhotosUI
import SwiftUI
import UIKit

enum HomeScreenKind: String, Codable {
    case outer, innerLandscape, innerPortrait, other

    var label: String {
        switch self {
        case .outer: return "Outer (folded)"
        case .innerLandscape: return "Inner (unfolded)"
        case .innerPortrait: return "Inner (unfolded, portrait)"
        case .other: return "Screen"
        }
    }

    /// Detects the iPhone Duo screen from the screenshot's pixel size.
    static func detect(_ size: CGSize) -> HomeScreenKind {
        func near(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= 4 && abs(a.height - b.height) <= 4 }
        if near(size, DuoScreen.outer) { return .outer }
        if near(size, DuoScreen.inner) { return .innerLandscape }
        if near(size, CGSize(width: DuoScreen.inner.height, height: DuoScreen.inner.width)) { return .innerPortrait }
        return .other
    }
}

/// Grid model in normalised screenshot coordinates (0...1).
struct HomeGrid: Codable, Equatable {
    var rect: CGRect
    var columns: Int
    var rows: Int
    /// Gap between neighbouring widgets, as a fraction of one column's width.
    var gap: Double

    /// Starting guesses; the user calibrates them.
    static func initial(for kind: HomeScreenKind) -> HomeGrid {
        switch kind {
        case .outer:
            return HomeGrid(rect: CGRect(x: 0.06, y: 0.08, width: 0.88, height: 0.72), columns: 4, rows: 6, gap: 0.16)
        case .innerLandscape:
            return HomeGrid(rect: CGRect(x: 0.05, y: 0.08, width: 0.90, height: 0.74), columns: 8, rows: 4, gap: 0.16)
        case .innerPortrait:
            return HomeGrid(rect: CGRect(x: 0.05, y: 0.06, width: 0.90, height: 0.78), columns: 8, rows: 10, gap: 0.16)
        case .other:
            return HomeGrid(rect: CGRect(x: 0.06, y: 0.08, width: 0.88, height: 0.72), columns: 4, rows: 6, gap: 0.16)
        }
    }

    static func saved(for kind: HomeScreenKind) -> HomeGrid {
        guard let data = UserDefaults.standard.data(forKey: "homeGrid.\(kind.rawValue)"),
              let grid = try? JSONDecoder().decode(HomeGrid.self, from: data) else { return initial(for: kind) }
        return grid
    }

    func save(for kind: HomeScreenKind) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "homeGrid.\(kind.rawValue)")
        }
    }

    /// Widget frame (normalised) for `size` with its top-left icon cell at (column, row).
    func slotRect(size: WidgetSize, column: Int, row: Int) -> CGRect {
        let span = size.span
        let cellW = rect.width / Double(columns), cellH = rect.height / Double(rows)
        let insetX = cellW * gap / 2, insetY = cellH * gap / 2
        return CGRect(
            x: rect.minX + Double(column) * cellW + insetX,
            y: rect.minY + Double(row) * cellH + insetY,
            width: Double(span.columns) * cellW - 2 * insetX,
            height: Double(span.rows) * cellH - 2 * insetY
        )
    }
}

extension WidgetSize {
    /// Icon cells a widget covers (iOS: small 2x2, medium 4x2, large 4x4).
    var span: (columns: Int, rows: Int) {
        switch self {
        case .small: return (2, 2)
        case .medium: return (4, 2)
        case .large: return (4, 4)
        }
    }
}

struct HomeSlot: Identifiable, Hashable {
    let id = UUID()
    var size: WidgetSize
    var column: Int
    var row: Int
    var effect: WallpaperEffect

    func name(on kind: HomeScreenKind) -> String {
        "\(kind == .outer ? "Outer" : "Inner") \(size.label.lowercased()) r\(row + 1) c\(column + 1)"
    }
}

struct AnimateHomeView: View {
    @State private var screenshot: UIImage?
    @State private var kind: HomeScreenKind = .other
    @State private var grid = HomeGrid.initial(for: .other)
    @State private var pickerItem: PhotosPickerItem?
    @State private var addSize: WidgetSize = .small
    @State private var slots: [HomeSlot] = []
    @State private var sameEffect = true
    @State private var effect: WallpaperEffect = .embers
    @State private var dragStart: CGRect?
    @State private var status: String?
    @State private var busy = false
    @State private var made: [(slot: HomeSlot, title: String, code: String?)] = []
    @EnvironmentObject private var store: CatalogStore
    /// Catalog wallpaper on the screenshotted screen ("" = not from the catalog).
    @State private var wallpaperID = ""
    /// How the wallpaper was saved with the app (Fill square, per screen, or Fit).
    @State private var savedAs: DuoSaveMode = .fill

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("1. Screenshot an empty Home Screen page").font(.headline)
                Text("Long-press the Home Screen, swipe to an empty page (add one if needed), then take a screenshot so only the wallpaper shows. For a perfect match turn OFF Perspective Zoom: Settings > Wallpaper > your wallpaper.")
                    .font(.footnote).foregroundStyle(.secondary)
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(screenshot == nil ? "Choose screenshot" : "Choose another screenshot", systemImage: "photo")
                }
                .buttonStyle(.bordered)

                if let screenshot {
                    Text("\(kind.label), \(Int(screenshot.size.width))x\(Int(screenshot.size.height)) px").font(.caption)

                    Text("2. Line the grid up").font(.headline)
                    Text("Drag to move the grid. Tip: put one widget on the page before the screenshot and match its outline, then remove it.")
                        .font(.footnote).foregroundStyle(.secondary)
                    canvas(screenshot)
                    calibration

                    Text("3. Add widget slots").font(.headline)
                    Picker("Size", selection: $addSize) {
                        ForEach(WidgetSize.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Tap the grid where the widget's top-left corner goes.")
                        .font(.footnote).foregroundStyle(.secondary)
                    slotList

                    Text("4. Wallpaper and effects").font(.headline)
                    Picker("Wallpaper on this screen", selection: $wallpaperID) {
                        Text("Not from the catalog").tag("")
                        ForEach(store.catalog.wallpapers) { Text($0.title).tag($0.id) }
                    }
                    if !wallpaperID.isEmpty {
                        Picker("Saved with", selection: $savedAs) {
                            ForEach(DuoSaveMode.allCases) { Text($0.label).tag($0) }
                        }
                        Text("With a catalog wallpaper the app gives each widget a code; the widget re-creates the animation itself, so it works even without file sharing.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Same effect for all", isOn: $sameEffect)
                    if sameEffect {
                        Picker("Effect", selection: $effect) {
                            ForEach(WallpaperEffect.allCases) { Text($0.label).tag($0) }
                        }
                    }

                    Button {
                        Task { await generate(from: screenshot) }
                    } label: {
                        Label("Generate \(slots.count) animation\(slots.count == 1 ? "" : "s")", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(slots.isEmpty || busy)

                    if busy { ProgressView() }
                    if let status { Text(status).font(.footnote) }
                    if !made.isEmpty { placementSteps }
                }
            }
            .padding()
        }
        .navigationTitle("Animate my Home Screen")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let cg = UIImage(data: data)?.cgImage {
                    // Work in pixels: one point per screenshot pixel.
                    let pixels = UIImage(cgImage: cg, scale: 1, orientation: .up)
                    screenshot = pixels
                    kind = HomeScreenKind.detect(pixels.size)
                    grid = HomeGrid.saved(for: kind)
                    slots = []
                    made = []
                }
                pickerItem = nil
            }
        }
        .onChange(of: grid) { newGrid in newGrid.save(for: kind) }
        .onChange(of: wallpaperID) { id in
            if let saved = DuoSaveMode.saved(for: id) { savedAs = saved.mode }
        }
    }

    // MARK: Canvas

    private func canvas(_ image: UIImage) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: w, height: h)
                // Grid cells
                Path { path in
                    let r = grid.rect
                    for c in 0 ... grid.columns {
                        let x = (r.minX + r.width * Double(c) / Double(grid.columns)) * w
                        path.move(to: CGPoint(x: x, y: r.minY * h))
                        path.addLine(to: CGPoint(x: x, y: r.maxY * h))
                    }
                    for row in 0 ... grid.rows {
                        let y = (r.minY + r.height * Double(row) / Double(grid.rows)) * h
                        path.move(to: CGPoint(x: r.minX * w, y: y))
                        path.addLine(to: CGPoint(x: r.maxX * w, y: y))
                    }
                }
                .stroke(.white.opacity(0.5), lineWidth: 0.5)
                // Slots
                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                    let s = grid.slotRect(size: slot.size, column: slot.column, row: slot.row)
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(.yellow, lineWidth: 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(.yellow.opacity(0.15)))
                        .overlay(Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.yellow))
                        .frame(width: s.width * w, height: s.height * h)
                        .offset(x: s.minX * w, y: s.minY * h)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        let start = dragStart ?? grid.rect
                        if dragStart == nil { dragStart = grid.rect }
                        grid.rect.origin = CGPoint(
                            x: start.minX + value.translation.width / w,
                            y: start.minY + value.translation.height / h
                        )
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { value in
                    addSlot(at: CGPoint(x: value.location.x / w, y: value.location.y / h))
                }
            )
        }
        .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
        .frame(maxHeight: 520)
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 6) {
            Stepper("Columns: \(grid.columns)", value: $grid.columns, in: 2 ... 12)
            Stepper("Rows: \(grid.rows)", value: $grid.rows, in: 2 ... 14)
            labeledSlider("Grid width", value: Binding(
                get: { grid.rect.width }, set: { grid.rect.size.width = $0 }
            ), range: 0.3 ... 1)
            labeledSlider("Grid height", value: Binding(
                get: { grid.rect.height }, set: { grid.rect.size.height = $0 }
            ), range: 0.2 ... 1)
            labeledSlider("Gap between widgets", value: $grid.gap, range: 0 ... 0.5)
            Button("Reset grid") { grid = HomeGrid.initial(for: kind) }.font(.footnote)
        }
        .font(.subheadline)
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 150, alignment: .leading)
            Slider(value: value, in: range)
        }
    }

    // MARK: Slots

    private func addSlot(at point: CGPoint) {
        let r = grid.rect
        guard r.contains(point) else { return }
        let span = addSize.span
        var column = Int((point.x - r.minX) / r.width * Double(grid.columns))
        var row = Int((point.y - r.minY) / r.height * Double(grid.rows))
        column = min(max(column, 0), max(grid.columns - span.columns, 0))
        row = min(max(row, 0), max(grid.rows - span.rows, 0))
        slots.append(HomeSlot(size: addSize, column: column, row: row, effect: effect))
    }

    private var slotList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($slots) { $slot in
                HStack {
                    Text("\(slotIndex(slot) + 1). \(slot.name(on: kind))").font(.subheadline)
                    Spacer()
                    if !sameEffect {
                        Picker("Effect", selection: $slot.effect) {
                            ForEach(WallpaperEffect.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                    }
                    Button(role: .destructive) {
                        slots.removeAll { $0.id == slot.id }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private func slotIndex(_ slot: HomeSlot) -> Int {
        slots.firstIndex { $0.id == slot.id } ?? 0
    }

    // MARK: Generate

    private func generate(from image: UIImage) async {
        busy = true
        defer { busy = false }
        made = []
        guard let cg = image.cgImage else { return }
        let pixelSize = CGSize(width: cg.width, height: cg.height)
        var failures: [String] = []
        for (index, slot) in slots.enumerated() {
            status = "Rendering \(index + 1) of \(slots.count)..."
            let r = grid.slotRect(size: slot.size, column: slot.column, row: slot.row)
            let crop = CGRect(
                x: r.minX * pixelSize.width, y: r.minY * pixelSize.height,
                width: r.width * pixelSize.width, height: r.height * pixelSize.height
            ).integral
            let chosen = sameEffect ? effect : slot.effect
            let title = slot.name(on: kind)
            let result: EffectRenderer.Result? = await Task.detached(priority: .userInitiated) {
                guard let piece = cg.cropping(to: crop) else { return nil }
                // Target = the crop itself: one screenshot pixel per screen pixel.
                return EffectRenderer.render(crop: UIImage(cgImage: piece), effect: chosen, target: crop.size, preview: false)
            }.value
            guard let result else {
                failures.append(title)
                continue
            }
            // Code for the widget to re-create it (no file sharing): the slot mapped back
            // onto the wallpaper as iOS fills the screen with it.
            var code: String?
            if let wallpaper = store.wallpaper(id: wallpaperID) {
                code = recipeCode(for: r, screen: pixelSize, wallpaper: wallpaper, effect: chosen)
            }
            let saved = await AnimationSaver.save(result, title: title)
            if saved.contains("✓") {
                made.append((slot, title, code))
            } else {
                failures.append("\(title): \(saved)")
                if code != nil { made.append((slot, title, code)) }
            }
        }
        status = "Done: \(made.count) of \(slots.count)." + (failures.isEmpty ? "" : "\nNot saved: " + failures.joined(separator: "; "))
    }

    /// Maps a slot (normalised on the screen) back onto the catalog wallpaper, the way the
    /// image was saved: iOS fills each screen with a centred crop of the saved image.
    private func recipeCode(for slot: CGRect, screen: CGSize, wallpaper: Catalog.Wallpaper, effect: WallpaperEffect) -> String {
        let original = CGSize(width: wallpaper.width ?? Int(screen.width), height: wallpaper.height ?? Int(screen.height))
        switch savedAs {
        case .fit:
            let square = CGSize(width: DuoScreen.squareSide, height: DuoScreen.squareSide)
            let crop = DuoMaster.masterRect(forScreenRect: slot, screen: screen, master: square)
            return AnimationRecipe(wallpaperID: wallpaper.id, master: .duoSquare, effect: effect, crop: crop).code
        case .fill, .perScreen:
            // The saved image is a cover crop of the original around the focal point.
            let aspect = savedAs == .fill ? 1 : screen.width / screen.height
            let saved = DuoMaster.coverRect(source: original, aspect: aspect, focal: focal(for: wallpaper.id))
            let inSaved = DuoMaster.masterRect(forScreenRect: slot, screen: screen, master: saved.size)
            let crop = CGRect(
                x: (saved.minX + inSaved.minX * saved.width) / original.width,
                y: (saved.minY + inSaved.minY * saved.height) / original.height,
                width: inSaved.width * saved.width / original.width,
                height: inSaved.height * saved.height / original.height
            )
            return AnimationRecipe(wallpaperID: wallpaper.id, master: .original, effect: effect, crop: crop).code
        }
    }

    private func focal(for id: String) -> CGPoint {
        DuoSaveMode.saved(for: id)?.focal ?? CGPoint(x: 0.5, y: 0.5)
    }

    private var placementSteps: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("5. Place them").font(.headline)
            Text("On the page you screenshotted (\(kind.label)):").font(.footnote)
            ForEach(Array(made.enumerated()), id: \.offset) { index, entry in
                Text("\(index + 1). Add a \(entry.slot.size.label) GIF Widget, drag it so its top-left is at row \(entry.slot.row + 1), column \(entry.slot.column + 1). Edit Widget: paste its code into Animation code (or Source \"\(entry.title)\"), Blend with wallpaper on.")
                    .font(.footnote)
                if let code = entry.code { RecipeCodeView(code: code) }
            }
            Text("If a widget looks shifted, re-check the grid on the screenshot and generate again.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
