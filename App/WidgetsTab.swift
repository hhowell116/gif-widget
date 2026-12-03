//
//  WidgetsTab.swift
//  GIFWidget
//
//  Bundled sample GIFs and catalog clips that a widget can show.
//

import AVKit
import SwiftUI

struct WidgetsTab: View {
    @EnvironmentObject private var store: CatalogStore
    private let samples = GIFLibrary.all

    var body: some View {
        NavigationStack {
            List {
                Section("Add a widget") {
                    Label("Long-press the Home Screen > Edit > Add Widget > GIF Widget.", systemImage: "1.circle")
                    Label("Long-press the widget > Edit Widget > Source.", systemImage: "2.circle")
                    Label("Black or frozen widget? Set Mode to Debug or Rotation test and send a screenshot.", systemImage: "ladybug")
                }

                MyGIFsSection()

                Section("Sample GIFs (\(samples.count))") {
                    ForEach(samples) { item in
                        NavigationLink {
                            SourceDetail(title: item.displayName, isClip: false) {
                                GIFPreview(url: item.url)
                            }
                        } label: {
                            Row(title: item.displayName, subtitle: "Bundled") {
                                GIFPreview(url: item.url)
                            }
                        }
                    }
                }

                Section("Clips (\(store.catalog.clips.count))") {
                    if store.catalog.clips.isEmpty {
                        Text(store.isLoading ? "Loading catalog..." : "No clips. Check your connection.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.catalog.clips) { clip in
                        NavigationLink {
                            SourceDetail(title: clip.title, isClip: true) {
                                ClipPlayer(url: clip.previewURL ?? clip.videoURL)
                            }
                        } label: {
                            Row(title: clip.title, subtitle: "Downloads to the widget on first use") {
                                RemoteImage(url: clip.posterURL)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Widgets")
            .refreshable { await store.refresh() }
        }
    }
}

private struct Row<Thumb: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let thumb: () -> Thumb

    var body: some View {
        HStack(spacing: 14) {
            thumb()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SourceDetail<Preview: View>: View {
    let title: String
    let isClip: Bool
    @ViewBuilder let preview: () -> Preview

    var body: some View {
        List {
            preview()
                .frame(height: 240)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .listRowInsets(EdgeInsets())
            Section("Show it in a widget") {
                Text("1. Long-press the Home Screen, tap Edit > Add Widget, and add GIF Widget (any size).")
                Text("2. Long-press the widget > Edit Widget.")
                Text("3. Source: \(title). Mode: Animated.")
                if isClip {
                    Text("The widget downloads this clip itself the first time (needs internet) and keeps about 2.5 s of it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Looping, muted video preview.
struct ClipPlayer: View {
    let url: URL?
    var playing = true
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        VideoPlayer(player: player)
            .disabled(true)
            .onAppear { update() }
            .onChange(of: playing) { _ in update() }
            .onDisappear {
                player?.pause()
                player = nil
                looper = nil
            }
    }

    /// Plays only while visible and active; under UI tests it never autoplays (a playing
    /// video keeps the app from going idle, which XCUITest waits for).
    private func update() {
        guard playing, !MemoryMonitor.isUITest else {
            player?.pause()
            return
        }
        if player == nil, let url {
            let queue = AVQueuePlayer()
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
            player = queue
        }
        player?.play()
    }
}
