//
//  WallpapersTab.swift
//  GIFWidget
//
//  Still wallpapers (one Duo wallpaper for both screens, or outer only) and live
//  wallpapers (Live Photos for the Lock Screen). Adapts to the folded (portrait)
//  and unfolded (landscape) iPhone Duo screens.
//

import SwiftUI
import Vision

/// Lock Screen: live wallpapers (Live Photos, Lock Screen loop).
struct LockWallpapersTab: View {
    @EnvironmentObject private var store: CatalogStore

    var body: some View {
        NavigationStack {
            WallpaperGrid(
                error: store.lastError,
                howTo: [
                    "Open a wallpaper and tap Make Live Photo.",
                    "Settings > Wallpaper > Add New Wallpaper > Photos, pick the Live Photo.",
                    "Turn on the Live Photo (Motion) button at the bottom, then Add.",
                    "Or tap Loop on Lock Screen for a looping animation while it plays (iOS 26+).",
                ]
            ) {
                ForEach(store.catalog.live) { item in
                    NavigationLink { LivePager(items: store.catalog.live, selection: item.id) } label: {
                        Tile(url: item.posterURL, badge: "LIVE")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lock.tile."+item.id)
                }
            }
            .navigationTitle("Lock Screen")
            .refreshable { await store.refresh() }
        }
    }
}

/// Home Screen: still wallpapers, saved full resolution (no upscaling) for the Duo.
struct HomeWallpapersTab: View {
    @EnvironmentObject private var store: CatalogStore

    private var homeWallpapers: [Catalog.Wallpaper] {
        store.catalog.wallpapers.filter(\.isDuo) + store.catalog.wallpapers.filter { !$0.isDuo }
    }

    var body: some View {
        NavigationStack {
            WallpaperGrid(
                error: store.lastError,
                howTo: [
                    "Open a wallpaper and tap Save for Duo (or Save outer only).",
                    "Settings > Wallpaper, then Customize under the Home Screen.",
                    "Tap Photo and choose the saved image. It can differ from the Lock Screen.",
                ],
                showAnimateHome: true
            ) {
                // Wide (Duo) art first: it fills the unfolded screen without cropping much.
                ForEach(homeWallpapers) { item in
                    NavigationLink { WallpaperPager(items: homeWallpapers, selection: item.id) } label: {
                        Tile(url: item.thumbURL ?? item.imageURL, badge: item.isDuo ? "DUO" : "PORTRAIT")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.tile."+item.id)
                }
            }
            .navigationTitle("Home Screen")
            .refreshable { await store.refresh() }
        }
    }
}

/// Scrolling adaptive grid (more columns when wide) with a short how-to on top.
private struct WallpaperGrid<Tiles: View>: View {
    let error: String?
    let howTo: [String]
    /// Shows the "Animate my Home Screen" entry above the grid.
    var showAnimateHome = false
    @ViewBuilder let tiles: () -> Tiles
    private let columns = [GridItem(.adaptive(minimum: 110, maximum: 220), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(howTo.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()

            if showAnimateHome {
                NavigationLink {
                    CalibrateHomeView()
                } label: {
                    Label("Animate my Home Screen (exact)", systemImage: "sparkles.rectangle.stack")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
                NavigationLink {
                    AnimateHomeView()
                } label: {
                    Text("Quick (approximate grid)").font(.footnote)
                }
                .padding(.horizontal)
            }

            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            LazyVGrid(columns: columns, spacing: 8) {
                tiles()
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }
}

/// Fixed-aspect tile. The image is an overlay on a sized clear shape, so an
/// aspect-fill image cannot grow the cell or catch touches outside it (which
/// broke scrolling in v0.2).
struct Tile: View {
    let url: URL?
    let badge: String?

    var body: some View {
        Color.clear
            .aspectRatio(0.7, contentMode: .fit)
            .overlay { RemoteImage(url: url) }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(badge).font(.caption2.bold()).padding(4)
                        .background(.ultraThinMaterial, in: Capsule()).padding(6)
                }
            }
    }
}

/// True when there is room to lay previews side by side (landscape, or the unfolded screen).
private struct WideLayoutReader<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(horizontal == .regular || vertical == .compact)
    }
}

// MARK: - Still wallpapers

/// Swipe left/right between wallpapers.
struct WallpaperPager: View {
    let items: [Catalog.Wallpaper]
    @State var selection: String

    var body: some View {
        TabView(selection: $selection) {
            ForEach(items) { item in
                WallpaperDetail(item: item, isActive: item.id == selection).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle(items.first { $0.id == selection }?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a still Home wallpaper is optimised for on the iPhone Duo. iOS uses one Home
/// wallpaper and centre-crops it per screen, so a square covers every orientation but
/// needs the most source pixels; a single-screen image is sharpest on that screen.
enum DuoSaveMode: String, CaseIterable, Identifiable {
    case square
    case innerLandscape
    case innerPortrait
    case outer
    /// Whole art on a blurred fill (shows as side bars on the device).
    case fit

    var id: String { rawValue }

    var label: String {
        switch self {
        case .square: return "All orientations (square)"
        case .innerLandscape: return "Unfolded landscape"
        case .innerPortrait: return "Unfolded portrait"
        case .outer: return "Folded"
        case .fit: return "Fit (blur sides)"
        }
    }

    var size: CGSize {
        switch self {
        case .square, .fit: return CGSize(width: DuoScreen.squareSide, height: DuoScreen.squareSide)
        case .innerLandscape: return DuoScreen.inner
        case .innerPortrait: return DuoScreen.innerPortrait
        case .outer: return DuoScreen.outer
        }
    }

    var aspect: CGFloat { size.width / size.height }

    static func defaultMode(isWide: Bool) -> DuoSaveMode { isWide ? .innerLandscape : .outer }

    /// Remembered per wallpaper so "Animate my Home Screen" maps slots onto the same image.
    static func saved(for id: String) -> (mode: DuoSaveMode, focal: CGPoint)? {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: "duoMode.\(id)"), let mode = DuoSaveMode(rawValue: raw) else { return nil }
        let focal = CGPoint(x: defaults.double(forKey: "duoFocalX.\(id)"), y: defaults.double(forKey: "duoFocalY.\(id)"))
        return (mode, focal)
    }

    func remember(for id: String, focal: CGPoint) {
        let defaults = UserDefaults.standard
        defaults.set(rawValue, forKey: "duoMode.\(id)")
        defaults.set(focal.x, forKey: "duoFocalX.\(id)")
        defaults.set(focal.y, forKey: "duoFocalY.\(id)")
    }
}

/// The three Duo screens, for previews.
enum DuoTarget: CaseIterable {
    case outer, innerPortrait, innerLandscape

    var aspect: CGFloat {
        switch self {
        case .outer: return DuoScreen.outerAspect
        case .innerPortrait: return 1 / DuoScreen.innerAspect
        case .innerLandscape: return DuoScreen.innerAspect
        }
    }

    var label: String {
        switch self {
        case .outer: return "Folded"
        case .innerPortrait: return "Unfolded, portrait"
        case .innerLandscape: return "Unfolded, landscape"
        }
    }
}

enum Subject {
    /// Centre of the most salient region (Vision), normalised with a top-left origin.
    static func center(of image: UIImage) -> CGPoint? {
        let small = DuoMaster.render(size: CGSize(width: 512, height: 512 * image.size.height / image.size.width)) { ctx in
            image.draw(in: ctx.format.bounds)
        }
        guard let cg = small.cgImage else { return nil }
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let box = request.results?.first?.salientObjects?.first?.boundingBox else { return nil }
        return CGPoint(x: box.midX, y: 1 - box.midY)
    }
}

struct WallpaperDetail: View {
    let item: Catalog.Wallpaper
    /// Set by the pager: only the visible page loads its image (all pages are built).
    var isActive = true
    @State private var image: UIImage?
    @State private var originalFile: URL?
    @State private var originalSize: CGSize = .zero
    /// Focal point and previews are only worked out once Advanced is opened.
    @State private var advancedReady = false
    @State private var preview: UIImage?
    @State private var focal = CGPoint(x: 0.5, y: 0.5)
    @State private var mode: DuoSaveMode = .outer
    @State private var enhance = true
    /// 1 = fill; lower shows more of the art (Hayden prefers zoomed out).
    @State private var zoom: Double = 1
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        RemoteImage(url: item.thumbURL ?? item.imageURL, contentMode: .fit)
                    }
                }
                .frame(maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button {
                    Task { await saveFull() }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(image == nil || busy)
                .accessibilityIdentifier("home.save")
                Text("Saves the whole picture at full quality, AI-enlarged if needed so it stays sharp on every Duo screen. Frame it in Settings > Wallpaper (pinch to zoom out, or Extend).")
                    .font(.caption).foregroundStyle(.secondary)

                DisclosureGroup("Advanced: crop for one screen") {
                VStack(spacing: 16) {
                Color.clear.frame(height: 0).task { await prepareAdvanced() }
                focalPicker

                WideLayoutReader { wide in
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                    layout {
                        screenPreview(.innerLandscape)
                        HStack(alignment: .top, spacing: 10) {
                            screenPreview(.innerPortrait)
                            screenPreview(.outer)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text("Optimize for").font(.subheadline.bold()).padding(.bottom, 4)
                    ForEach(DuoSaveMode.allCases) { option in
                        Button {
                            mode = option
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: mode == option ? "largecircle.fill.circle" : "circle")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(option.label)
                                    Text(sharpness(for: option)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.subheadline)

                if mode != .fit {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Zoom \(Int(zoom * 100))%")
                            Slider(value: $zoom, in: 0.6 ... 1, step: 0.05) { editing in
                                if !editing { renderPreview() }
                            }
                        }
                        Text("100% fills the screen. Lower shows more of the art; the edges become a soft blurred extension. (iOS's wallpaper editor may also offer Extend for photos that don't fit.)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }

                Toggle(isOn: $enhance) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Enhance (AI upscale)")
                        Text(Upscaler.isBundled
                             ? "Real-ESRGAN anime model, used when the picture needs enlarging"
                             : "Model not in this build: Lanczos scaling instead")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Button {
                    Task { await save() }
                } label: {
                    Label("Save \(Int(mode.size.width))x\(Int(mode.size.height))", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(image == nil || busy)
                }
                .padding(.top, 8)
                }
                if busy { ProgressView() }

                if let image {
                    NavigationLink {
                        AnimateForWidgetView(image: image, title: item.title, wallpaperID: item.id)
                    } label: {
                        Label("Animate for widget", systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center).accessibilityIdentifier("home.status") }

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.isDuo
                         ? "Wide art: Unfolded landscape uses it directly and is the sharpest when unfolded."
                         : "Portrait art: best Folded or Unfolded portrait. Landscape and square crop more of it.")
                    Text("iOS uses one Home wallpaper for every screen and crops it to fit each. Settings > Wallpaper > Customize (Home Screen) > Photo, choose the saved image.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let source = item.sourceURL {
                    Link("Source: \(source.host ?? "page")", destination: source).font(.footnote)
                }
            }
            .padding()
        }
        // The pager builds every page: only the visible one holds its picture in memory.
        .task(id: isActive) {
            if isActive {
                await load()
            } else {
                image = nil
                preview = nil
                advancedReady = false
            }
        }
        .onChange(of: mode) { _ in renderPreview() }
    }

    /// Source pixels in the crop vs the saved size.
    private func sharpness(for option: DuoSaveMode) -> String {
        guard let image else { return "" }
        if option == .fit {
            let target = DuoMaster.fitRect(for: image.size, in: option.size).size
            return Upscaler.sharpnessLabel(source: image.size, target: target, enhance: enhance)
        }
        let region = DuoMaster.zoomRect(source: image.size, aspect: option.aspect, focal: focal, zoom: CGFloat(zoom))
        let target = CGSize(width: option.size.width, height: option.size.height)
        // Pixels per output pixel of the region (the part inside the art is what counts).
        return Upscaler.sharpnessLabel(source: region.size, target: target, enhance: enhance)
    }

    /// The whole picture with a draggable dot for the subject.
    private var focalPicker: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let full = image {
                    Image(uiImage: full).resizable().frame(width: geo.size.width, height: geo.size.height)
                } else {
                    RemoteImage(url: item.thumbURL ?? item.imageURL, contentMode: .fit)
                }
                Circle()
                    .strokeBorder(.yellow, lineWidth: 3)
                    .background(Circle().fill(.yellow.opacity(0.3)))
                    .frame(width: 28, height: 28)
                    .offset(x: focal.x * geo.size.width - 14, y: focal.y * geo.size.height - 14)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        focal = CGPoint(
                            x: min(max(value.location.x / geo.size.width, 0), 1),
                            y: min(max(value.location.y / geo.size.height, 0), 1)
                        )
                    }
                    .onEnded { _ in renderPreview() }
            )
        }
        .aspectRatio(CGFloat(item.width ?? 2) / CGFloat(item.height ?? 3), contentMode: .fit)
        .frame(maxHeight: 360)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottom) {
            Text("Drag the dot onto the character").font(.caption2).padding(4)
                .background(.ultraThinMaterial, in: Capsule()).padding(6)
        }
    }

    /// What one screen shows: iOS centre-crops the saved image to the screen.
    private func screenPreview(_ target: DuoTarget) -> some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(target.aspect, contentMode: .fit)
                .overlay {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(target.label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Off the main thread; only while Advanced is open.
    private func renderPreview() {
        guard advancedReady, let image else { return }
        let mode = mode, focal = focal, zoom = CGFloat(zoom)
        Task {
            preview = await Task.detached(priority: .userInitiated) { () -> UIImage in
                let small = DuoMaster.render(size: CGSize(width: 900, height: 900 * image.size.height / image.size.width)) { ctx in
                    image.draw(in: ctx.format.bounds)
                }
                let side: CGFloat = 900
                if mode == .fit { return DuoMaster.square(small, side: side) }
                let size = CGSize(width: side, height: side / mode.aspect)
                let region = DuoMaster.zoomRect(source: small.size, aspect: mode.aspect, focal: focal, zoom: zoom)
                return DuoMaster.zoomed(small, region: region, size: size)
            }.value
        }
    }

    /// First time Advanced opens: find the subject (Vision) in the background, then previews.
    private func prepareAdvanced() async {
        guard !advancedReady, let image else { return }
        if DuoSaveMode.saved(for: item.id) == nil,
           let subject = await Task.detached(priority: .userInitiated, operation: { Subject.center(of: image) }).value {
            focal = subject
        }
        advancedReady = true
        renderPreview()
    }

    private func load() async {
        guard image == nil else { return }
        do {
            let file = try await Caches.download(item.imageURL, into: "wallpapers", fallbackExtension: "jpg")
            // A working copy of at most 3072 px: some catalog art is 6828x10220 (~280 MB
            // decoded), which crashed the app when shown full size. Save to Photos reads
            // the original file itself.
            Breadcrumbs.log("wallpaper \(item.id): decode working copy")
            let decoded = await Task.detached(priority: .userInitiated) { () -> (UIImage, CGSize)? in
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: 3072,
                      ] as CFDictionary)
                else { return nil }
                return (UIImage(cgImage: cg), CGSize(width: w, height: h))
            }.value
            guard let (loaded, size) = decoded else {
                status = "Downloaded file is not an image."
                return
            }
            originalFile = file
            originalSize = size
            image = loaded
            if let saved = DuoSaveMode.saved(for: item.id) {
                mode = saved.mode
                if let savedZoom = UserDefaults.standard.object(forKey: "duoZoom.\(item.id)") as? Double { zoom = savedZoom }
                focal = saved.focal
            } else {
                mode = .defaultMode(isWide: item.isDuo || loaded.size.width > loaded.size.height * 1.2)
            }
        } catch {
            status = "Download failed: \(error.localizedDescription)"
        }
    }

    /// The whole art, uncropped. Already big enough (short side >= 2670): the downloaded
    /// file is saved as is (no re-encoding). Smaller: AI-enlarged to a 2670 short side
    /// and saved as HEIC 0.95.
    private func saveFull() async {
        guard let file = originalFile, originalSize.width > 0 else { return }
        busy = true
        defer { busy = false }
        let original = originalSize
        let need = DuoScreen.squareSide / min(original.width, original.height)
        do {
            if need <= 1.02 {
                try await PhotoSaver.saveImageFile(file)
                status = "Saved the original \(Int(original.width))x\(Int(original.height)) to Photos ✓"
                return
            }
            status = "Enlarging \(String(format: "%.2fx", need))..."
            Breadcrumbs.log("save full \(item.id): upscale \(Int(original.width))x\(Int(original.height)) x\(String(format: "%.2f", need))")
            let target = CGSize(width: (original.width * need).rounded(), height: (original.height * need).rounded())
            let start = Date()
            let (output, method) = await Task.detached(priority: .userInitiated) { () -> (UIImage, Upscaler.Method) in
                // Small art only gets here (short side < 2670), so the full decode is modest.
                guard let full = UIImage(contentsOfFile: file.path) else { return (UIImage(), .none) }
                return Upscaler.resize(full, to: target, enhance: true)
            }.value
            Breadcrumbs.log("save full \(item.id): \(method.rawValue) in \(Int(Date().timeIntervalSince(start)))s")
            let size = try await PhotoSaver.saveImage(output)
            status = "Saved \(Int(size.width))x\(Int(size.height)) (\(method.rawValue)) to Photos ✓"
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }

    private func save() async {
        guard let image else { return }
        busy = true
        defer { busy = false }
        let mode = mode, focal = focal, enhance = enhance, zoom = CGFloat(zoom)
        status = "Preparing \(Int(mode.size.width))x\(Int(mode.size.height))..."
        let (output, method): (UIImage, Upscaler.Method) = await Task.detached(priority: .userInitiated) {
            if mode == .fit {
                // Art fitted into the square (upscaled if needed), over the blurred fill.
                let fit = DuoMaster.fitRect(for: image.size, in: mode.size).size
                let (art, method) = Upscaler.resize(image, to: CGSize(width: fit.width.rounded(), height: fit.height.rounded()), enhance: enhance)
                return (DuoMaster.square(art, side: DuoScreen.squareSide), method)
            }
            // The region at this zoom (cover crop at 100 %), at the source's own pixels,
            // then exactly to the target size. Below 100 % the rest is a blurred extension.
            let region = DuoMaster.zoomRect(source: image.size, aspect: mode.aspect, focal: focal, zoom: zoom)
            let inside = region.intersection(CGRect(origin: .zero, size: image.size)).integral
            let scale = mode.size.width / region.width
            let crop = DuoMaster.render(size: inside.size) { _ in image.draw(at: CGPoint(x: -inside.minX, y: -inside.minY)) }
            let artSize = CGSize(width: (inside.width * scale).rounded(), height: (inside.height * scale).rounded())
            let (art, method) = Upscaler.resize(crop, to: artSize, enhance: enhance)
            return (DuoMaster.zoomed(image, region: region, size: mode.size, art: art), method)
        }.value
        do {
            let size = try await PhotoSaver.saveImage(output)
            mode.remember(for: item.id, focal: focal)
            UserDefaults.standard.set(zoom, forKey: "duoZoom.\(item.id)")
            status = "Saved \(Int(size.width))x\(Int(size.height)) (\(method.rawValue)) to Photos ✓"
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }
}


// MARK: - Live wallpapers

struct LivePager: View {
    let items: [Catalog.VideoItem]
    @State var selection: String

    var body: some View {
        TabView(selection: $selection) {
            ForEach(items) { item in
                LiveWallpaperDetail(item: item, isActive: item.id == selection).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle(items.first { $0.id == selection }?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LiveWallpaperDetail: View {
    let item: Catalog.VideoItem
    /// Set by the pager: only the visible page plays its video.
    var isActive = true
    @State private var status: String?
    @State private var busy = false
    @State private var format: LivePhotoMaker.Format = .camera
    /// The Lock Screen plays wallpaper Live Photos slowed down (iOS 17+); 2x compensates.
    /// "Normal" is one fixed, tested speed (the Lock Screen plays motion slowed down, so the
    /// clip is sped up 1.5x); "0.5x" plays it slower. No other speeds.
    static let normalSpeed = 1.5
    @State private var slow = false
    @State private var saveTask: Task<Void, Never>?
    @State private var exportURL: URL?
    private var speed: Double { slow ? 0.5 : Self.normalSpeed }
    /// AI-upscale the key photo (what the Lock Screen shows at rest) when the video is small.
    @State private var enhanceStill = true

    private func speedLabel(_ value: Double) -> String {
        value < 1 ? "0.5x" : "normal"
    }

    /// Every downloadable version of this wallpaper (portrait and/or wide).
    private var sources: [Catalog.VideoSource] {
        var list: [Catalog.VideoSource] = []
        if let url = item.videoURL {
            list.append(Catalog.VideoSource(
                videoURL: url, videoWidth: item.videoWidth ?? item.width, videoHeight: item.videoHeight ?? item.height
            ))
        }
        if let wide = item.wide { list.append(wide) }
        return list
    }

    /// The source giving the most output pixels for `format` (4K wide where available).
    private func bestSource(for format: LivePhotoMaker.Format) -> (source: Catalog.VideoSource, size: CGSize?)? {
        // Camera style is portrait and <=1920 px: use the small mobile source (a few MB)
        // rather than the 4K wide one, so the download is fast and the crop is minimal.
        if format == .camera, let mobile = sources.first {
            return (mobile, LivePhotoMaker.expectedSize(width: mobile.videoWidth, height: mobile.videoHeight, format: format))
        }
        return sources
            .map { ($0, LivePhotoMaker.expectedSize(width: $0.videoWidth, height: $0.videoHeight, format: format)) }
            .max { ($0.1.map { $0.width * $0.height } ?? 0) < ($1.1.map { $0.width * $0.height } ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ClipPlayer(url: item.previewURL ?? item.videoURL, playing: isActive)
                    .aspectRatio(CGFloat(item.width ?? 9) / CGFloat(item.height ?? 16), contentMode: .fit)
                    .frame(maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Picker("Speed", selection: $slow) {
                    Text("Normal").tag(false)
                    Text("0.5x (slow)").tag(true)
                }
                .pickerStyle(.segmented)

                Button {
                    saveTask = Task { await autoSave() }
                } label: {
                    Label("Save Live Photo", systemImage: "livephoto").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy || sources.isEmpty)
                .accessibilityIdentifier("live.save")
                if busy {
                    HStack {
                        ProgressView()
                        Button("Cancel", role: .cancel) { saveTask?.cancel() }
                    }
                }

                Button {
                    saveTask = Task { await exportForWorkTweaks() }
                } label: {
                    Label("Export for WorkTweaks (looping video)", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || sources.isEmpty)
                Text("A seamless loop up to 12 s (MP4, sized for the Duo) for WorkTweaks, which plays it continuously without a player. Saved to Photos; Share to put it in Files.")
                    .font(.caption).foregroundStyle(.secondary)
                if let exportURL {
                    ShareLink(item: exportURL) { Label("Share / Save to Files", systemImage: "square.and.arrow.up") }
                }
                Text("Picks the sharpest version that works: it saves, checks Photos made it a Live Photo, and steps down (size, frame rate) if not, removing the failed tries.")
                    .font(.caption).foregroundStyle(.secondary)

                DisclosureGroup("Advanced") {
                VStack(spacing: 14) {
                // Radio list: the labels are long, so not a segmented control.
                VStack(spacing: 0) {
                    // Duo-size (2670 px) Live Photos do not enable Motion, so it is not offered.
                    ForEach(LivePhotoMaker.Format.allCases.filter { $0 != .sharpDuo }) { option in
                        Button {
                            format = option
                        } label: {
                            HStack {
                                Image(systemName: format == option ? "largecircle.fill.circle" : "circle")
                                Text(formatLabel(option)).multilineTextAlignment(.leading)
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.subheadline)

                Button {
                    Task { await make(format: format) }
                } label: {
                    Label("Make Live Photo", systemImage: "livephoto").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || sources.isEmpty)

                Toggle("Enhance key photo (AI upscale)", isOn: $enhanceStill)
                    .font(.subheadline)

                if format == .sharpDuo {
                    Text("If Motion isn't available for this one, try Balanced.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                }
                .padding(.top, 8)
                }


                Button {
                    Task { await loopOnLockScreen() }
                } label: {
                    Label("Loop on Lock Screen", systemImage: "lock.rectangle.stack").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || sources.isEmpty)
                .accessibilityIdentifier("live.loop")

                Button {
                    Task { await saveVideoOnly() }
                } label: {
                    Label("Save video only", systemImage: "film").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || item.videoURL == nil)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center).accessibilityIdentifier("live.status") }

                if let source = item.sourceURL {
                    Link("Source: \(source.host ?? "page")", destination: source).font(.footnote)
                }
            }
            .padding()
        }
    }

    private func formatLabel(_ option: LivePhotoMaker.Format) -> String {
        guard let size = bestSource(for: option)?.size else { return option.label }
        return "\(option.label), \(Int(size.width))x\(Int(size.height))"
    }

    /// Publishes a 3:4 loop as Now Playing animated artwork (iOS 26+). 1080x1440 by
    /// default from the largest source; the About tab has a 720x960 debug fallback.
    private func loopOnLockScreen() async {
        busy = true
        defer { busy = false }
        let standardOnly = UserDefaults.standard.bool(forKey: "loopStandardRes")
        guard let source = bestSource(for: .folded)?.source else { return }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(source.videoURL, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            status = "Making loop..."
            let loop = try await LoopMaker.make(from: file, size: standardOnly ? LoopMaker.standard : LoopMaker.high)
            try LockScreenLooper.shared.start(title: item.title, loop: loop)
            status = (LockScreenLooper.shared.lastResult ?? "Looping.")
                + "\nLock the phone to see it. Stop it here or from the Lock Screen (pause)."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    /// Fallback: the full video, to turn into a Live Photo with intoLive.
    private func saveVideoOnly() async {
        guard let url = item.videoURL else { return }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(url, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            try await PhotoSaver.saveVideo(file)
            status = "Saved the video to Photos. Open it in intoLive to make a Live Photo."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    /// Tries the camera-style version first (30 fps, at most 1920 px) and steps down
    /// until Photos marks the result as a Live Photo; failed tries are deleted together
    /// at the end (iOS asks once). Photos' Live check is the best signal the app has; it
    /// can't test the Lock Screen's own Motion check.
    private func autoSave() async {
        busy = true
        defer { busy = false }
        // Camera-style first (what the Lock Screen accepts for Motion); never above
        // 1920 px (a 2670 px Live Photo would not enable Motion on the Duo).
        let attempts: [(LivePhotoMaker.Format, Int32?)] = [(.camera, 30), (.folded, 30), (.balanced, 30)]
        var failed: [String] = []
        var lastCheck = ""
        for (index, attempt) in attempts.enumerated() {
            if Task.isCancelled { break }
            guard let source = bestSource(for: attempt.0)?.source else { continue }
            do {
                // Downloaded once and cached; later tries reuse the file.
                status = "Try \(index + 1) of \(attempts.count): downloading..."
                var started = Date()
                Breadcrumbs.log("live \(item.id): try \(index + 1) download \(source.videoURL.lastPathComponent)")
                // Only the opening seconds are used: fetch just that part of the file when possible.
                var (file, full) = try await VideoPrefix.download(source.videoURL, seconds: 3 * max(speed, 1) + 0.5)
                var downloadTime = Date().timeIntervalSince(started)
                if Task.isCancelled { break }
                status = "Try \(index + 1) of \(attempts.count): making \(attempt.0.label)..."
                started = Date()
                Breadcrumbs.log("live \(item.id): try \(index + 1) encode \(attempt.0.rawValue) from \(full ? "full file" : "prefix")")
                var pair: LivePhotoMaker.Pair
                do {
                    pair = try await LivePhotoMaker.make(
                        from: file, seconds: 3, format: attempt.0, speed: speed, fps: attempt.1, enhanceStill: false
                    )
                } catch where !full {
                    // The prefix was too short for this clip: get the whole file once and retry.
                    Breadcrumbs.log("live \(item.id): prefix too short (\(error)), full download")
                    let fullStart = Date()
                    file = try await VideoPrefix.downloadFull(source.videoURL)
                    full = true
                    downloadTime += Date().timeIntervalSince(fullStart)
                    started = Date()
                    pair = try await LivePhotoMaker.make(
                        from: file, seconds: 3, format: attempt.0, speed: speed, fps: attempt.1, enhanceStill: false
                    )
                }
                let encodeTime = Date().timeIntervalSince(started)
                if Task.isCancelled { break }
                let id = try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
                lastCheck = await PhotoSaver.verifyLivePhoto(localIdentifier: id)
                let size = "\(Int(pair.size.width))x\(Int(pair.size.height)) at \(pair.fps) fps"
                let timing = String(format: "download %.0fs (%@), encode %.0fs", downloadTime, full ? "full" : "prefix", encodeTime)
                Breadcrumbs.lastExport = "\(item.title): \(size), \(timing), \(lastCheck)"
                Breadcrumbs.log("live \(item.id): \(timing), \(lastCheck)")
                if lastCheck.hasPrefix("Saved as Live Photo") || lastCheck.hasPrefix("?") {
                    // "?" = can't read back (no read access): keep the first one.
                    if !failed.isEmpty { try? await PhotoBridge.delete(localIdentifiers: failed) }
                    status = "\(lastCheck)\n\(size), \(speedLabel(speed)) speed (\(timing))."
                        + "\nSettings > Wallpaper > Add New Wallpaper > Photos, pick it, Live Photo (Motion) on."
                    return
                }
                if let id { failed.append(id) }
            } catch {
                lastCheck = error.localizedDescription
                Breadcrumbs.log("live \(item.id): error \(lastCheck)")
            }
        }
        if !failed.isEmpty { try? await PhotoBridge.delete(localIdentifiers: failed) }
        status = Task.isCancelled
            ? "Cancelled."
            : "No version was accepted as a Live Photo (\(lastCheck)). Try Advanced, or Save video only for intoLive."
    }

    /// WorkTweaks plays a video as a continuous wallpaper without a Now Playing player.
    /// Wide art makes an unfolded-landscape loop, portrait art a folded-screen loop; as large
    /// as the source allows up to the Duo's 2670 px, never upscaled, H.264 MP4.
    private func exportForWorkTweaks() async {
        busy = true
        defer { busy = false }
        let wide = item.wide ?? (item.isDuo ? sources.first : nil)
        guard let source = wide ?? sources.first else { return }
        let aspect = wide != nil ? DuoScreen.innerAspect : DuoScreen.outerAspect
        do {
            status = "Downloading video..."
            Breadcrumbs.log("worktweaks \(item.id): download")
            let file = try await Caches.download(source.videoURL, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            if Task.isCancelled { status = "Cancelled."; return }
            status = "Making a seamless loop..."
            let started = Date()
            let loop = try await LoopMaker.make(
                from: file, size: LoopMaker.standard, seconds: 12, fade: 1.0,
                aspect: aspect, maxLongSide: DuoScreen.squareSide
            )
            try await PhotoSaver.saveVideo(loop.video)
            exportURL = loop.video
            let summary = "\(Int(loop.size.width))x\(Int(loop.size.height)), \(String(format: "%.1f", loop.seconds)) s loop"
            Breadcrumbs.log("worktweaks \(item.id): \(summary) in \(Int(Date().timeIntervalSince(started)))s")
            status = "Saved a \(summary) to Photos ✓ Open it in WorkTweaks."
        } catch {
            status = "Export failed: \(error.localizedDescription)"
            Breadcrumbs.log("worktweaks \(item.id): error \(error.localizedDescription)")
        }
    }

    private func make(format: LivePhotoMaker.Format) async {
        guard let source = bestSource(for: format)?.source else { return }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(source.videoURL, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            status = "Making Live Photo..."
            var pair = try await LivePhotoMaker.make(from: file, seconds: 3, format: format, speed: speed, enhanceStill: enhanceStill)
            var paired = await PhotoSaver.preflightLivePhoto(photo: pair.photo, video: pair.video, size: pair.size)
            var id = try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
            var check = await PhotoSaver.verifyLivePhoto(localIdentifier: id)
            var note = ""
            if check.hasPrefix("✗"), pair.fps == 60 {
                // Photos did not take the 60 fps version as Live: try again at 30 fps.
                status = "60 fps not accepted, retrying at 30 fps..."
                pair = try await LivePhotoMaker.make(from: file, seconds: 3, format: format, speed: speed, fps: 30, enhanceStill: enhanceStill)
                paired = await PhotoSaver.preflightLivePhoto(photo: pair.photo, video: pair.video, size: pair.size)
                id = try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
                check = await PhotoSaver.verifyLivePhoto(localIdentifier: id)
                note = "\n(60 fps copy was not Live; you can delete it in Photos.)"
            }
            let size = "\(Int(pair.size.width))x\(Int(pair.size.height))"
            status = "\(check)\n\(format.label): \(size) at \(pair.fps) fps, \(speedLabel(speed)) speed, "
                + "cover at \(String(format: "%.2f", pair.stillSeconds)) s, pair check \(paired ? "✓" : "✗")" + note
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }
}
