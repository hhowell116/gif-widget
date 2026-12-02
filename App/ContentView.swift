//
//  ContentView.swift
//  GIFWidget
//
//  Previews the bundled GIFs and explains how to add the widget.
//

import SwiftUI

struct ContentView: View {
    private let items = GIFLibrary.all

    var body: some View {
        NavigationStack {
            List {
                Section("Add the widget") {
                    Label("Long-press the Home Screen and tap Edit > Add Widget.", systemImage: "1.circle")
                    Label("Search for GIF Widget and pick a size.", systemImage: "2.circle")
                    Label("Long-press the widget > Edit Widget to choose a GIF.", systemImage: "3.circle")
                    Label("Widget black or frozen? Set Mode to Debug or Rotation test and send a screenshot.", systemImage: "ladybug")
                }

                Section("Bundled GIFs (\(items.count))") {
                    if items.isEmpty {
                        Text("No GIFs found. Add .gif files to the repo's gifs/ folder and rebuild.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items) { item in
                        HStack(spacing: 16) {
                            GIFPreview(url: item.url)
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            Text(item.displayName)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    Text("Sideloaded with a free Apple ID, the app expires after 7 days. Re-sign it in Sideloadly to keep the widget.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("GIF Widget")
        }
    }
}

/// In-app preview. The app is a normal process, so a TimelineView drives playback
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
