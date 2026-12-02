//
//  AboutTab.swift
//  GIFWidget
//

import SwiftUI
import WidgetKit

struct AboutTab: View {
    @EnvironmentObject private var store: CatalogStore
    @State private var cacheBytes: Int64 = Caches.size()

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
                    LabeledContent("App cache", value: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                    Button("Clear app cache", role: .destructive) {
                        Caches.clear()
                        cacheBytes = Caches.size()
                    }
                    Button("Reload widgets") { WidgetCenter.shared.reloadAllTimelines() }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Widget clips are cached inside the widget itself. Reload widgets asks iOS to redraw them.")
                }

                Section("Credits") {
                    Link("Source code (MIT)", destination: URL(string: "https://github.com/hhowell116/gif-widget")!)
                    Text("Animation: ClockHandKit, KeyringWidget, WidgetAnimation (MIT). Wallpapers and clips are linked from their sites and downloaded on your phone, not redistributed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("About")
            .onAppear { cacheBytes = Caches.size() }
        }
    }
}
