//
//  GIFWidget.swift
//  GIFWidgetExtension
//

import ClockHandKit
import SwiftUI
import WidgetKit

struct GIFEntry: TimelineEntry {
    let date: Date
    var mode: WidgetMode = .animated
    var name: String = ""
    var gif: DecodedGIF?
    var error: String?
    var debugLines: [String] = []
}

struct GIFProvider: AppIntentTimelineProvider {
    /// Frame and memory caps. Widget extensions are killed at roughly 30 MB,
    /// and every decoded frame is held as a bitmap while WidgetKit archives the view.
    static let maxFrames = 48
    static let memoryBudget = 8 * 1024 * 1024

    func placeholder(in context: Context) -> GIFEntry {
        GIFEntry(date: .now)
    }

    func snapshot(for configuration: SelectGIFIntent, in context: Context) async -> GIFEntry {
        makeEntry(for: configuration, in: context)
    }

    func timeline(for configuration: SelectGIFIntent, in context: Context) async -> Timeline<GIFEntry> {
        // The animation runs from the clock-hand effect, so one entry is enough.
        Timeline(entries: [makeEntry(for: configuration, in: context)], policy: .never)
    }

    private func makeEntry(for configuration: SelectGIFIntent, in context: Context) -> GIFEntry {
        let mode = configuration.mode
        var entry = GIFEntry(date: .now, mode: mode)
        let item = GIFLibrary.item(id: configuration.gif?.id)
        entry.name = item?.displayName ?? ""

        // Enough pixels for a sharp aspect-fill at 2x; the budget may lower it further.
        let longest = max(context.displaySize.width, context.displaySize.height)
        let maxPixelSize = min(720, Int(max(longest, 158) * 2))

        let start = Date()
        if let item, mode != .rotationTest {
            do {
                entry.gif = try GIFDecoder.decode(
                    url: item.url,
                    maxFrames: mode == .still ? 1 : Self.maxFrames,
                    maxPixelSize: maxPixelSize,
                    memoryBudget: Self.memoryBudget
                )
            } catch {
                entry.error = error.localizedDescription
            }
        } else if item == nil {
            entry.error = "no GIFs found in bundle"
        }

        if mode == .debug {
            let decodeMs = Int(Date().timeIntervalSince(start) * 1000)
            let gifsDir = GIFLibrary.directory
            var lines = [
                "GIF Widget \(Diagnostics.appVersion)",
                "iOS \(UIDevice.current.systemVersion)",
                "family \(context.family) \(Int(context.displaySize.width))x\(Int(context.displaySize.height))pt",
                "bundle \(Bundle.main.bundleURL.lastPathComponent)",
                "gifs dir: \(gifsDir == nil ? "NOT FOUND" : "found"), \(GIFLibrary.all.count) gif(s)",
                "selected: \(configuration.gif?.id ?? "none") -> \(item?.url.lastPathComponent ?? "nil")",
            ]
            if let gif = entry.gif {
                lines += [
                    "frames \(gif.frames.count)/\(gif.sourceFrameCount), failed \(gif.failedFrames)",
                    "frame px \(Int(gif.pixelSize.width))x\(Int(gif.pixelSize.height)), cap \(maxPixelSize)",
                    String(format: "bitmaps %.1f MB, loop %.2fs", Double(gif.bitmapBytes) / 1_048_576, gif.totalDuration),
                ]
            }
            lines += [
                "decode \(decodeMs) ms, mem \(Diagnostics.memoryFootprintMB())",
                "clockhand \(Diagnostics.clockHandProbe())",
                "error: \(entry.error ?? "none")",
            ]
            entry.debugLines = lines
        }
        return entry
    }
}

struct GIFWidgetView: View {
    var entry: GIFEntry

    var body: some View {
        switch entry.mode {
        case .debug:
            DebugView(lines: entry.debugLines)
        case .rotationTest:
            RotationTestView()
        case .still:
            if let frame = entry.gif?.frames.first {
                Image(uiImage: frame)
                    .resizable()
                    .scaledToFill()
            } else {
                MessageView(entry: entry)
            }
        case .animated:
            if let gif = entry.gif {
                AnimatedGIFView(gif: gif)
            } else {
                MessageView(entry: entry)
            }
        }
    }

    static func background(for mode: WidgetMode) -> Color {
        switch mode {
        case .debug: return Color(red: 0.05, green: 0.35, blue: 0.40)
        case .rotationTest: return .orange
        case .animated, .still: return .black
        }
    }
}

struct MessageView: View {
    var entry: GIFEntry

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "photo.stack")
                .font(.title2)
            Text(entry.error ?? (entry.name.isEmpty ? "No GIFs bundled" : "Can't read \(entry.name)"))
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DebugView: View {
    var lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(lines.indices, id: \.self) { i in
                Text(lines[i])
                    .lineLimit(2)
            }
        }
        .font(.system(size: 9, design: .monospaced))
        .minimumScaleFactor(0.5)
        .foregroundStyle(.white)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A white bar driven only by ClockHandKit, no masks or images.
/// Turning bar: the private effect works. Still bar: ClockHandKit is not applying.
/// Corner square: the arc-mask frame trick (red/blue each second). Empty: masks broken.
struct RotationTestView: View {
    var body: some View {
        ZStack {
            Capsule()
                .fill(.white)
                .frame(width: 8, height: 60)
                .offset(y: -30)
                .clockHandRotationEffect(period: .custom(4))
            Circle()
                .fill(.white)
                .frame(width: 14, height: 14)
            // Arc-mask trick on plain colours: should alternate red/blue every second.
            ArcFramePlayer(durations: [1, 1]) { i in
                i == 0 ? Color.red : Color.blue
            }
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(10)
            Text("Bar: 4 s per turn\nSquare: red/blue each 1 s")
                .font(.caption2)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct GIFWidget: Widget {
    let kind = "GIFWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectGIFIntent.self, provider: GIFProvider()) { entry in
            GIFWidgetView(entry: entry)
                .containerBackground(GIFWidgetView.background(for: entry.mode), for: .widget)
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
