//
//  ContentView.swift
//  GIFWidget
//

import MediaPlayer
import SwiftUI

struct ContentView: View {
    @StateObject private var store = CatalogStore()

    var body: some View {
        TabView {
            WidgetsTab()
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2") }
            LockWallpapersTab()
                .tabItem { Label("Lock", systemImage: "lock.iphone") }
            HomeWallpapersTab()
                .tabItem { Label("Home", systemImage: "photo.on.rectangle") }
            LayoutsTab()
                .tabItem { Label("Layouts", systemImage: "rectangle.3.group") }
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .safeAreaInset(edge: .top, spacing: 0) { NowLoopingBar() }
        .overlay(alignment: .bottomLeading) {
            // UI tests only: Now Playing state readable from any tab.
            if MemoryMonitor.isUITest {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Breadcrumbs.lastExport)
                            .accessibilityIdentifier("test.lastExport")
                        Text(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil ? "nowplaying none" : "nowplaying set")
                            .accessibilityIdentifier("test.nowPlaying")
                    }
                    .font(.system(size: 8))
                }
                .allowsHitTesting(false)
            }
        }
        .environmentObject(store)
        .task { await store.refresh() }
    }
}

@MainActor
final class CatalogStore: ObservableObject {
    @Published var catalog: Catalog = CatalogClient.cached() ?? .empty
    @Published var isLoading = false
    @Published var lastError: String?

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        if let fresh = await CatalogClient.fetch() {
            catalog = fresh
            lastError = nil
        } else {
            lastError = "Could not download the catalog. Showing the cached copy."
        }
    }

    func wallpaper(id: String?) -> Catalog.Wallpaper? {
        catalog.wallpapers.first { $0.id == id }
    }
}

/// In-app GIF preview. The app is a normal process, so a TimelineView drives playback
/// here; the widget uses the clock-hand effect instead.
struct GIFPreview: View {
    let url: URL
    @State private var gif: DecodedGIF?

    var body: some View {
        Group {
            if let gif, !gif.frames.isEmpty {
                TimelineView(.animation) { context in
                    Image(uiImage: gif.frames[frameIndex(gif, at: context.date)])
                        .resizable()
                        .scaledToFill()
                }
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .task {
            gif = try? GIFDecoder.decode(url: url, maxFrames: 120, maxPixelSize: 216, memoryBudget: 16 * 1024 * 1024)
        }
    }

    private func frameIndex(_ gif: DecodedGIF, at date: Date) -> Int {
        let total = gif.totalDuration
        guard total > 0 else { return 0 }
        var t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: total)
        for (i, d) in gif.durations.enumerated() {
            if t < d { return i }
            t -= d
        }
        return gif.frames.count - 1
    }
}

/// Remote image with a grey placeholder.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: contentMode)
            } else if phase.error != nil {
                Color.secondary.opacity(0.2).overlay(Image(systemName: "exclamationmark.triangle"))
            } else {
                Color.secondary.opacity(0.2).overlay(ProgressView())
            }
        }
    }
}
