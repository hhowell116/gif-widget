//
//  GIFWidget.swift
//  GIFWidgetExtension
//

import SwiftUI
import WidgetKit

struct GIFEntry: TimelineEntry {
    let date: Date
    let name: String
    let gif: DecodedGIF?
}

struct GIFProvider: AppIntentTimelineProvider {
    /// Frame and memory caps. Widget extensions are killed at roughly 30 MB,
    /// and every decoded frame is held as a bitmap while WidgetKit archives the view.
    static let maxFrames = 48
    static let memoryBudget = 10 * 1024 * 1024

    func placeholder(in context: Context) -> GIFEntry {
        GIFEntry(date: .now, name: "", gif: nil)
    }

    func snapshot(for configuration: SelectGIFIntent, in context: Context) async -> GIFEntry {
        makeEntry(for: configuration, in: context)
    }

    func timeline(for configuration: SelectGIFIntent, in context: Context) async -> Timeline<GIFEntry> {
        // The animation runs from the clock-hand effect, so one entry is enough.
        Timeline(entries: [makeEntry(for: configuration, in: context)], policy: .never)
    }

    private func makeEntry(for configuration: SelectGIFIntent, in context: Context) -> GIFEntry {
        guard let item = GIFLibrary.item(id: configuration.gif?.id) else {
            return GIFEntry(date: .now, name: "", gif: nil)
        }
        // Enough pixels for a sharp aspect-fill at 2x; the budget may lower it further.
        let longest = max(context.displaySize.width, context.displaySize.height)
        let maxPixelSize = min(720, Int(max(longest, 158) * 2))
        let gif = GIFDecoder.decode(
            url: item.url,
            maxFrames: Self.maxFrames,
            maxPixelSize: maxPixelSize,
            memoryBudget: Self.memoryBudget
        )
        return GIFEntry(date: .now, name: item.displayName, gif: gif)
    }
}

struct GIFWidgetView: View {
    var entry: GIFEntry

    var body: some View {
        if let gif = entry.gif {
            AnimatedGIFView(gif: gif)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "photo.stack")
                    .font(.title2)
                Text(entry.name.isEmpty ? "No GIFs bundled" : "Can't read \(entry.name)")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct GIFWidget: Widget {
    let kind = "GIFWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectGIFIntent.self, provider: GIFProvider()) { entry in
            GIFWidgetView(entry: entry)
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("GIF")
        .description("Loops a GIF on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct GIFWidgetBundle: WidgetBundle {
    var body: some Widget {
        GIFWidget()
    }
}
