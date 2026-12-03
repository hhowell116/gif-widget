//
//  AboutTab.swift
//  GIFWidget
//

import MediaPlayer
import SwiftUI
import WidgetKit

struct AboutTab: View {
    @EnvironmentObject private var store: CatalogStore
    @State private var cacheBytes: Int64 = Caches.size()
    @State private var downloadsBytes: Int64 = CacheMaintenance.size(of: AboutTab.downloadFolders)
    @State private var widgetClearNote: String?

    static let downloadFolders = ["wallpapers", "live-downloads", "clip-downloads", "lock-loops", "recipe-sources"]

    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func refreshSizes() {
        cacheBytes = Caches.size()
        downloadsBytes = CacheMaintenance.size(of: Self.downloadFolders)
    }
    @ObservedObject private var looper = LockScreenLooper.shared
    /// Debug fallback: 720x960 Lock Screen loops (default is 1080x1440 when the source allows).
    @AppStorage("loopStandardRes") private var loopStandardRes = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("App") {
                    LabeledContent("Version", value: version)
                    LabeledContent("iOS", value: UIDevice.current.systemVersion)
                    Text(SharedContainer.statusLine).font(.caption)
                }

                Section("Diagnostics") {
                    LabeledContent("Last Live Photo export", value: Breadcrumbs.lastExport)
                    LabeledContent("Peak memory", value: "\(MemoryMonitor.shared.peakMB) MB (now \(MemoryMonitor.shared.currentMB) MB)")
                        .accessibilityIdentifier("about.peakMemory")
                    LabeledContent("Now Playing", value: MPNowPlayingInfoCenter.default().nowPlayingInfo == nil ? "none" : "set")
                        .accessibilityIdentifier("about.nowPlaying")
                    // Plain, live-updating values (also read by the UI tests).
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("peak \(MemoryMonitor.shared.peakMB) MB")
                                .accessibilityIdentifier("about.peakValue")
                            Text(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil ? "nowplaying none" : "nowplaying set")
                                .accessibilityIdentifier("about.nowPlayingValue")
                        }
                        .font(.caption2.monospaced())
                    }
                    LabeledContent("AI upscaler", value: Upscaler.isBundled ? "bundled" : "not in this build (Lanczos)")
                    Text(Breadcrumbs.tail()).font(.caption2.monospaced()).textSelection(.enabled)
                    ShareLink(item: Breadcrumbs.url) { Label("Share app log", systemImage: "doc.text") }
                    Text(PhotoBridge.statusLine).font(.caption)
                }

                Section {
                    LabeledContent("Animated artwork keys", value: looper.supportedKeys.isEmpty ? "none" : looper.supportedKeys.joined(separator: ", "))
                    LabeledContent("Audio", value: looper.audioStatus)
                    LabeledContent("Looping", value: looper.title ?? "no")
                    if let result = looper.lastResult { Text(result).font(.caption) }
                    Toggle("Loop at 720x960 (debug)", isOn: $loopStandardRes)
                } header: {
                    Text("Lock Screen Loop diagnostics")
                } footer: {
                    Text("iOS shows only the still image in Low Power Mode, Low Data Mode, when hot, with Reduce Motion, or with Auto-Play Animated Images off.")
                }

                Section("Catalog") {
                    LabeledContent("Generated", value: store.catalog.generated ?? "not loaded")
                    LabeledContent("Wallpapers", value: "\(store.catalog.wallpapers.count)")
                    LabeledContent("Live wallpapers", value: "\(store.catalog.live.count)")
                    LabeledContent("Clips", value: "\(store.catalog.clips.count)")
                    LabeledContent("Layouts", value: "\(store.catalog.layouts.count)")
                    Text(CatalogClient.remoteURL.absoluteString).font(.caption).textSelection(.enabled)
                    if let error = store.lastError { Text(error).font(.caption).foregroundStyle(.red) }
                    Button("Reload catalog") { Task { await store.refresh() } }
                }

                Section {
                    LabeledContent("Downloaded wallpapers & clips", value: format(downloadsBytes))
                    Button("Clear downloaded wallpapers & clips", role: .destructive) {
                        CacheMaintenance.clear(Self.downloadFolders)
                        refreshSizes()
                    }
                    LabeledContent("All app cache", value: format(cacheBytes))
                    Button("Clear all app cache", role: .destructive) {
                        Caches.clear()
                        refreshSizes()
                    }
                    Button("Clear widget cache") {
                        widgetClearNote = CacheMaintenance.requestWidgetClear()
                            ? "The widget clears its cache on its next refresh."
                            : "No shared folder on this install: the widget clears entries unused for 14 days by itself."
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    if let widgetClearNote { Text(widgetClearNote).font(.caption) }
                    Button("Reload widgets") { WidgetCenter.shared.reloadAllTimelines() }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("The widget keeps its own cache (clip frames, animation codes), separate from the app. Reload widgets asks iOS to redraw them.")
                }

                Section("Credits") {
                    Link("Source code (MIT)", destination: URL(string: "https://github.com/hhowell116/gif-widget")!)
                    Text("Animation: ClockHandKit, KeyringWidget, WidgetAnimation (MIT). Wallpapers and clips are linked from their sites and downloaded on your phone, not redistributed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("About")
            .onAppear { refreshSizes() }
        }
    }
}
