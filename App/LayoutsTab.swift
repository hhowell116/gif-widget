//
//  LayoutsTab.swift
//  GIFWidget
//
//  Home Screen layout guides: mockup, steps, and the wallpaper they use.
//

import SwiftUI

struct LayoutsTab: View {
    @EnvironmentObject private var store: CatalogStore

    var body: some View {
        NavigationStack {
            List(store.catalog.layouts) { layout in
                NavigationLink { LayoutDetail(layout: layout) } label: {
                    HStack(spacing: 14) {
                        RemoteImage(url: layout.imageURL)
                            .frame(width: 56, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(layout.title)
                    }
                }
            }
            .overlay {
                if store.catalog.layouts.isEmpty {
                    Text(store.isLoading ? "Loading catalog..." : "No layouts yet.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Layouts")
            .refreshable { await store.refresh() }
        }
    }
}

struct LayoutDetail: View {
    @EnvironmentObject private var store: CatalogStore
    let layout: Catalog.Layout

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(url: layout.imageURL, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let wallpaper = store.wallpaper(id: layout.wallpaperId) {
                    NavigationLink { WallpaperPager(items: store.catalog.wallpapers, selection: wallpaper.id) } label: {
                        Label("Open wallpaper: \(wallpaper.title)", systemImage: "photo").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                }
            }
            .padding()
        }
        .navigationTitle(layout.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Steps are Markdown; render inline styling (bold) line by line.
    private var paragraphs: [AttributedString] {
        layout.steps
            .components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { line in
                (try? AttributedString(
                    markdown: line,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )) ?? AttributedString(line)
            }
    }
}
