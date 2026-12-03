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
                    AnimateHomeView()
                } label: {
                    Label("Animate my Home Screen (from a screenshot)", systemImage: "sparkles.rectangle.stack")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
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
                WallpaperDetail(item: item).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle(items.first { $0.id == selection }?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// How a still wallpaper is saved for the iPhone Duo.
enum DuoSaveMode: String, CaseIterable, Identifiable {
    /// One square image that covers every screen (crops, never pads), around the focal point.
    case fill
    /// Separate images for outer, inner portrait and inner landscape.
    case perScreen
    /// Whole art on a blurred fill (shows as side bars on the device).
    case fit

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fill: return "Fill (recommended)"
        case .perScreen: return "Separate per screen"
        case .fit: return "Fit (blur sides)"
        }
    }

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

/// The three Duo screens a Home wallpaper has to cover.
enum DuoTarget: CaseIterable {
    case outer, innerPortrait, innerLandscape

    var size: CGSize {
        switch self {
        case .outer: return DuoScreen.outer
        case .innerPortrait: return DuoScreen.innerPortrait
        case .innerLandscape: return DuoScreen.inner
        }
    }

    var aspect: CGFloat { size.width / size.height }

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
    @State private var image: UIImage?
    @State private var preview: UIImage?
    @State private var focal = CGPoint(x: 0.5, y: 0.5)
    @State private var mode: DuoSaveMode = .fill
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if !item.isDuo {
                    Text("Portrait art: best on the folded screen and unfolded portrait. Fill crops it for unfolded landscape; drag the dot to keep the character in frame.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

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

                Picker("Save as", selection: $mode) {
                    ForEach(DuoSaveMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                Button {
                    Task { await save() }
                } label: {
                    Label(saveLabel, systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(image == nil || busy)

                if let image {
                    NavigationLink {
                        AnimateForWidgetView(image: image, title: item.title, wallpaperID: item.id)
                    } label: {
                        Label("Animate for widget", systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center) }

                VStack(alignment: .leading, spacing: 4) {
                    switch mode {
                    case .fill:
                        Text("Fill saves one square image that covers every screen with no bars; each screen shows the part around the dot. Use it for the Home Screen and/or Lock Screen.")
                    case .perScreen:
                        Text("Saves three images. iOS uses one Home wallpaper for all screens, so pick the one for how you mostly hold the phone, or set it again after unfolding.")
                    case .fit:
                        Text("Fit keeps the whole picture and fills the rest with a blur, which shows as side bars on the Duo.")
                    }
                    Text("Settings > Wallpaper > Customize (Home Screen) > Photo, choose the saved image.")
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
        .task { await load() }
        .onChange(of: mode) { _ in renderPreview() }
    }

    private var saveLabel: String {
        switch mode {
        case .fill: return "Save for Duo (square, fills every screen)"
        case .perScreen: return "Save 3 images (one per screen)"
        case .fit: return "Save for Duo (fit, blurred sides)"
        }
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

    /// What one screen shows with the current mode.
    private func screenPreview(_ target: DuoTarget) -> some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(target.aspect, contentMode: .fit)
                .overlay {
                    if let picture = previewImage(for: target) {
                        Image(uiImage: picture).resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(target.label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func previewImage(for target: DuoTarget) -> UIImage? {
        guard let preview else { return nil }
        switch mode {
        case .perScreen:
            return image.map { DuoMaster.cover($0, aspect: target.aspect, focal: focal, maxSize: CGSize(width: 600, height: 600)) }
        case .fill, .fit:
            // iOS fills each screen with the centre of the square.
            return preview
        }
    }

    private func renderPreview() {
        guard let image else { return }
        let small = DuoMaster.render(size: CGSize(width: 900, height: 900 * image.size.height / image.size.width)) { ctx in
            image.draw(in: ctx.format.bounds)
        }
        preview = master(from: small, side: 900)
    }

    private func master(from image: UIImage, side: CGFloat) -> UIImage {
        switch mode {
        case .fit:
            return DuoMaster.square(image, side: side)
        case .fill, .perScreen:
            return DuoMaster.cover(image, aspect: 1, focal: focal, maxSize: CGSize(width: side, height: side))
        }
    }

    private func load() async {
        guard image == nil else { return }
        do {
            let file = try await Caches.download(item.imageURL, into: "wallpapers", fallbackExtension: "jpg")
            guard let loaded = UIImage(contentsOfFile: file.path) else {
                status = "Downloaded file is not an image."
                return
            }
            image = loaded
            if let saved = DuoSaveMode.saved(for: item.id) {
                mode = saved.mode
                focal = saved.focal
            } else if let subject = await Task.detached(priority: .userInitiated, operation: { Subject.center(of: loaded) }).value {
                focal = subject
            }
            renderPreview()
        } catch {
            status = "Download failed: \(error.localizedDescription)"
        }
    }

    private func save() async {
        guard let image else { return }
        busy = true
        defer { busy = false }
        do {
            var sizes: [String] = []
            switch mode {
            case .fill:
                // Never upscaled: the square is as big as the art allows, up to 2670.
                let output = DuoMaster.cover(image, aspect: 1, focal: focal,
                                             maxSize: CGSize(width: DuoScreen.squareSide, height: DuoScreen.squareSide))
                sizes.append(sizeText(try await PhotoSaver.saveImage(output)))
            case .perScreen:
                for target in DuoTarget.allCases {
                    let output = DuoMaster.cover(image, aspect: target.aspect, focal: focal, maxSize: target.size)
                    sizes.append("\(target.label) " + sizeText(try await PhotoSaver.saveImage(output)))
                }
            case .fit:
                let output = DuoMaster.square(image, side: DuoScreen.squareSide)
                sizes.append(sizeText(try await PhotoSaver.saveImage(output)))
            }
            mode.remember(for: item.id, focal: focal)
            status = "Saved " + sizes.joined(separator: ", ") + " to Photos ✓"
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }

    private func sizeText(_ size: CGSize) -> String {
        "\(Int(size.width))x\(Int(size.height))"
    }
}


// MARK: - Live wallpapers

struct LivePager: View {
    let items: [Catalog.VideoItem]
    @State var selection: String

    var body: some View {
        TabView(selection: $selection) {
            ForEach(items) { item in
                LiveWallpaperDetail(item: item).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .navigationTitle(items.first { $0.id == selection }?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LiveWallpaperDetail: View {
    let item: Catalog.VideoItem
    @State private var status: String?
    @State private var busy = false
    @State private var format: LivePhotoMaker.Format = .sharpDuo
    /// The Lock Screen plays wallpaper Live Photos slowed down (iOS 17+); 2x compensates.
    @State private var speed: Double = 2

    private func speedLabel(_ value: Double) -> String {
        value == 1 ? "1x" : value == 1.5 ? "1.5x" : "2x"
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
        sources
            .map { ($0, LivePhotoMaker.expectedSize(width: $0.videoWidth, height: $0.videoHeight, format: format)) }
            .max { ($0.1.map { $0.width * $0.height } ?? 0) < ($1.1.map { $0.width * $0.height } ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ClipPlayer(url: item.previewURL ?? item.videoURL)
                    .aspectRatio(CGFloat(item.width ?? 9) / CGFloat(item.height ?? 16), contentMode: .fit)
                    .frame(maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Radio list: the labels are long, so not a segmented control.
                VStack(spacing: 0) {
                    ForEach(LivePhotoMaker.Format.allCases) { option in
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
                .buttonStyle(.borderedProminent)
                .disabled(busy || sources.isEmpty)

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Lock Screen speed", selection: $speed) {
                        Text("1x").tag(1.0)
                        Text("1.5x").tag(1.5)
                        Text("2x").tag(2.0)
                    }
                    .pickerStyle(.segmented)
                    Text("The Lock Screen plays Live Photos in slow motion; 2x makes it look like normal speed. 60 fps when the video allows.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if format == .sharpDuo {
                    Text("If Motion isn't available for this one, try Balanced.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Button {
                    Task { await loopOnLockScreen() }
                } label: {
                    Label("Loop on Lock Screen", systemImage: "lock.rectangle.stack").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || sources.isEmpty)

                Button {
                    Task { await saveVideoOnly() }
                } label: {
                    Label("Save video only", systemImage: "film").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || item.videoURL == nil)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center) }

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

    private func make(format: LivePhotoMaker.Format) async {
        guard let source = bestSource(for: format)?.source else { return }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(source.videoURL, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            status = "Making Live Photo..."
            var pair = try await LivePhotoMaker.make(from: file, seconds: 3, format: format, speed: speed)
            var paired = await PhotoSaver.preflightLivePhoto(photo: pair.photo, video: pair.video, size: pair.size)
            var id = try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
            var check = await PhotoSaver.verifyLivePhoto(localIdentifier: id)
            var note = ""
            if check.hasPrefix("✗"), pair.fps == 60 {
                // Photos did not take the 60 fps version as Live: try again at 30 fps.
                status = "60 fps not accepted, retrying at 30 fps..."
                pair = try await LivePhotoMaker.make(from: file, seconds: 3, format: format, speed: speed, fps: 30)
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
