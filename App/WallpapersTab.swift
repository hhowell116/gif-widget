//
//  WallpapersTab.swift
//  GIFWidget
//
//  Still wallpapers (one Duo wallpaper for both screens, or outer only) and live
//  wallpapers (Live Photos for the Lock Screen). Adapts to the folded (portrait)
//  and unfolded (landscape) iPhone Duo screens.
//

import SwiftUI

struct WallpapersTab: View {
    @EnvironmentObject private var store: CatalogStore
    private let columns = [GridItem(.adaptive(minimum: 110, maximum: 220), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let error = store.lastError {
                    Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                }
                header("Live wallpapers (\(store.catalog.live.count))")
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.catalog.live) { item in
                        NavigationLink { LivePager(items: store.catalog.live, selection: item.id) } label: {
                            Tile(url: item.posterURL, badge: "LIVE")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)

                header("Wallpapers (\(store.catalog.wallpapers.count))")
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.catalog.wallpapers) { item in
                        NavigationLink { WallpaperPager(items: store.catalog.wallpapers, selection: item.id) } label: {
                            Tile(url: item.thumbURL ?? item.imageURL, badge: item.isDuo ? "DUO" : nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .navigationTitle("Wallpapers")
            .refreshable { await store.refresh() }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top])
    }
}

/// Fixed-aspect tile. The image is an overlay on a sized clear shape, so an
/// aspect-fill image cannot grow the cell or catch touches outside it (which
/// broke scrolling in v0.2).
private struct Tile: View {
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

struct WallpaperDetail: View {
    let item: Catalog.Wallpaper
    @State private var image: UIImage?
    @State private var duo: UIImage?
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                WideLayoutReader { wide in
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                    layout {
                        preview(title: "Unfolded (inner, 2670x1878)", aspect: DuoScreen.innerAspect)
                        preview(title: "Folded (outer, 1398x2034)", aspect: DuoScreen.outerAspect)
                            .frame(maxWidth: wide ? 260 : 220)
                    }
                }

                Button {
                    Task { await save(duo: true) }
                } label: {
                    Label("Save for Duo (2670x1878)", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(duo == nil || busy)

                Button {
                    Task { await save(duo: false) }
                } label: {
                    Label("Save outer only (1398x2034)", systemImage: "rectangle.portrait").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(image == nil || busy)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center) }

                VStack(alignment: .leading, spacing: 4) {
                    Text("iPhone Duo uses one wallpaper for both screens: unfolded shows all of it, folded shows the middle.")
                    Text("Settings > Wallpaper > Add New Wallpaper > Photos, pick the saved image. If needed, pinch to adjust the framing once folded and once unfolded.")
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
    }

    @ViewBuilder
    private func preview(title: String, aspect: CGFloat) -> some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    if let duo {
                        Image(uiImage: duo).resizable().scaledToFill()
                    } else {
                        RemoteImage(url: item.thumbURL ?? item.imageURL)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title).font(.caption).foregroundStyle(.secondary)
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
            duo = await Task.detached(priority: .userInitiated) { PhotoSaver.duoWallpaper(loaded) }.value
        } catch {
            status = "Download failed: \(error.localizedDescription)"
        }
    }

    private func save(duo isDuo: Bool) async {
        guard let image else { return }
        busy = true
        defer { busy = false }
        do {
            let output = isDuo ? (duo ?? PhotoSaver.duoWallpaper(image)) : PhotoSaver.centerCrop(image, to: DuoScreen.outer)
            let size = try await PhotoSaver.saveImage(output)
            status = "Saved \(Int(size.width))x\(Int(size.height)) to Photos ✓"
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

    /// Wide source for the Duo version: the item itself if it is wide, else its wide variant.
    private var duoSource: Catalog.VideoSource? {
        if item.isDuo, let url = item.videoURL {
            return Catalog.VideoSource(videoURL: url, videoWidth: item.videoWidth, videoHeight: item.videoHeight)
        }
        return item.wide
    }

    private var portraitSource: Catalog.VideoSource? {
        guard !item.isDuo, let url = item.videoURL else { return nil }
        return Catalog.VideoSource(videoURL: url, videoWidth: item.videoWidth ?? item.width, videoHeight: item.videoHeight ?? item.height)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ClipPlayer(url: item.previewURL ?? item.videoURL)
                    .aspectRatio(CGFloat(item.width ?? 9) / CGFloat(item.height ?? 16), contentMode: .fit)
                    .frame(maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let duoSource {
                    makeButton(
                        title: "Make Duo Live Photo (wide)",
                        source: duoSource, aspect: DuoScreen.innerAspect, prominent: true
                    )
                }
                if let portraitSource {
                    makeButton(
                        title: "Make Live Photo (outer, portrait)",
                        source: portraitSource, aspect: DuoScreen.outerAspect, prominent: duoSource == nil
                    )
                }

                Button {
                    Task { await loopOnLockScreen() }
                } label: {
                    Label("Loop on Lock Screen", systemImage: "lock.rectangle.stack").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || item.videoURL == nil)

                Button {
                    Task { await saveVideoOnly() }
                } label: {
                    Label("Save video only", systemImage: "film").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || item.videoURL == nil)

                if let status { Text(status).font(.footnote).multilineTextAlignment(.center) }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Set it as your Lock Screen").font(.headline)
                    Text("1. Make the Live Photo (it keeps about 3 s). The wide Duo version reveals more when unfolded.")
                    Text("2. Settings > Wallpaper > Add New Wallpaper > Photos, pick it.")
                    Text("3. Turn on the Live Photo (Motion) button at the bottom, then Add. Adjust the framing folded and unfolded if needed.")
                    Text("4. Wake the phone or press and hold the Lock Screen to see it move.")
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let source = item.sourceURL {
                    Link("Source: \(source.host ?? "page")", destination: source).font(.footnote)
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func makeButton(title: String, source: Catalog.VideoSource, aspect: CGFloat, prominent: Bool) -> some View {
        let expected = LivePhotoMaker.expectedSize(width: source.videoWidth, height: source.videoHeight, aspect: aspect)
        let label = Label(
            expected.map { "\(title), \(Int($0.width))x\(Int($0.height))" } ?? title,
            systemImage: "livephoto"
        )
        .frame(maxWidth: .infinity)
        if prominent {
            Button { Task { await make(source: source, aspect: aspect) } } label: { label }
                .buttonStyle(.borderedProminent).disabled(busy)
        } else {
            Button { Task { await make(source: source, aspect: aspect) } } label: { label }
                .buttonStyle(.bordered).disabled(busy)
        }
    }

    /// Publishes a 3:4 loop as Now Playing animated artwork (iOS 26+).
    private func loopOnLockScreen() async {
        busy = true
        defer { busy = false }
        let highRes = UserDefaults.standard.bool(forKey: "loopHighRes")
        // 3:4 crops best from the wide/4K source when there is one.
        guard let url = (highRes ? duoSource?.videoURL : nil) ?? item.videoURL else { return }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(url, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            status = "Making loop..."
            let loop = try await LoopMaker.make(from: file, size: highRes ? LoopMaker.high : LoopMaker.standard)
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

    private func make(source: Catalog.VideoSource, aspect: CGFloat) async {
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(source.videoURL, into: "live-downloads", fallbackExtension: "mp4", timeout: 300)
            status = "Making Live Photo..."
            let pair = try await LivePhotoMaker.make(from: file, seconds: 3, aspect: aspect)
            let size = "\(Int(pair.size.width))x\(Int(pair.size.height))"
            let paired = await PhotoSaver.preflightLivePhoto(photo: pair.photo, video: pair.video, size: pair.size)
            let id = try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
            let check = await PhotoSaver.verifyLivePhoto(localIdentifier: id)
            status = "\(check)\nMade \(size), cover at \(String(format: "%.2f", pair.stillSeconds)) s, "
                + "pair check \(paired ? "✓" : "✗")"
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }
}
