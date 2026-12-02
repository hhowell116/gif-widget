//
//  WallpapersTab.swift
//  GIFWidget
//
//  Still wallpapers (save inner/outer crops) and live wallpapers (make a Live Photo).
//

import SwiftUI

/// iPhone Duo screen sizes the crops are made for.
enum ScreenCrop: CaseIterable {
    case inner, outer

    var size: CGSize {
        switch self {
        case .inner: return CGSize(width: 1878, height: 2670)
        case .outer: return CGSize(width: 1398, height: 2034)
        }
    }

    var label: String {
        "Save \(self == .inner ? "inner" : "outer") (\(Int(size.width))x\(Int(size.height)))"
    }
}

struct WallpapersTab: View {
    @EnvironmentObject private var store: CatalogStore
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let error = store.lastError {
                    Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                }
                header("Live wallpapers (\(store.catalog.live.count))")
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.catalog.live) { item in
                        NavigationLink { LiveWallpaperDetail(item: item) } label: {
                            Tile(url: item.posterURL, badge: "LIVE")
                        }
                    }
                }
                .padding(.horizontal)

                header("Wallpapers (\(store.catalog.wallpapers.count))")
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.catalog.wallpapers) { item in
                        NavigationLink { WallpaperDetail(item: item) } label: {
                            Tile(url: item.thumbURL ?? item.imageURL, badge: nil)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle("Wallpapers")
            .refreshable { await store.refresh() }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top])
    }
}

private struct Tile: View {
    let url: URL?
    let badge: String?

    var body: some View {
        RemoteImage(url: url)
            .frame(height: 160)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(badge).font(.caption2.bold()).padding(4)
                        .background(.ultraThinMaterial, in: Capsule()).padding(6)
                }
            }
    }
}

struct WallpaperDetail: View {
    let item: Catalog.Wallpaper
    @State private var image: UIImage?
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
                            .overlay(ProgressView())
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                ForEach(ScreenCrop.allCases, id: \.self) { crop in
                    Button {
                        Task { await save(crop) }
                    } label: {
                        Label(crop.label, systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(image == nil || busy)
                }

                if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                Text("Then: Settings > Wallpaper > Add New Wallpaper > Photos, pick the saved image.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let source = item.sourceURL {
                    Link("Source: \(source.host ?? "page")", destination: source).font(.footnote)
                }
            }
            .padding()
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            let file = try await Caches.download(item.imageURL, into: "wallpapers", fallbackExtension: "jpg")
            image = UIImage(contentsOfFile: file.path)
            if image == nil { status = "Downloaded file is not an image." }
        } catch {
            status = "Download failed: \(error.localizedDescription)"
        }
    }

    private func save(_ crop: ScreenCrop) async {
        guard let image else { return }
        busy = true
        defer { busy = false }
        do {
            let cropped = PhotoSaver.centerCrop(image, to: crop.size)
            try await PhotoSaver.saveImage(cropped)
            status = "Saved \(Int(crop.size.width))x\(Int(crop.size.height)) to Photos."
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }
}

struct LiveWallpaperDetail: View {
    let item: Catalog.VideoItem
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ClipPlayer(url: item.previewURL ?? item.videoURL)
                    .aspectRatio(CGFloat(item.width ?? 9) / CGFloat(item.height ?? 16), contentMode: .fit)
                    .frame(maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button {
                    Task { await make() }
                } label: {
                    Label(busy ? "Working..." : "Make Live Photo", systemImage: "livephoto").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || item.videoURL == nil)

                Button {
                    Task { await saveVideoOnly() }
                } label: {
                    Label("Save video only", systemImage: "film").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(busy || item.videoURL == nil)

                if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Set it as your Lock Screen").font(.headline)
                    Text("1. Tap Make Live Photo. It downloads the video, keeps about 3 s and saves a Live Photo to Photos.")
                    Text("2. Settings > Wallpaper > Add New Wallpaper > Photos, pick the Live Photo.")
                    Text("3. Make sure the Live Photo (Motion) button at the bottom is on, then Add.")
                    Text("4. Press and hold the Lock Screen (or wake the phone) to see it move.")
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let source = item.sourceURL {
                    Link("Source: \(source.host ?? "page")", destination: source).font(.footnote)
                }
            }
            .padding()
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Fallback: the full video, to turn into a Live Photo with intoLive.
    private func saveVideoOnly() async {
        guard let url = item.videoURL else { return }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(url, into: "live-downloads", fallbackExtension: "mp4", timeout: 120)
            try await PhotoSaver.saveVideo(file)
            status = "Saved the video to Photos. Open it in intoLive to make a Live Photo."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    private func make() async {
        guard let url = item.videoURL else { return }
        busy = true
        defer { busy = false }
        do {
            status = "Downloading video..."
            let file = try await Caches.download(url, into: "live-downloads", fallbackExtension: "mp4", timeout: 120)
            status = "Making Live Photo..."
            let pair = try await LivePhotoMaker.make(from: file, seconds: 3)
            try await PhotoSaver.saveLivePhoto(photo: pair.photo, video: pair.video)
            status = "Saved a Live Photo to Photos."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }
}
