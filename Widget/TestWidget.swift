//
//  TestWidget.swift
//  GIFWidgetExtension
//
//  "GIF Widget Test": the simplest possible widget, for device diagnosis.
//  StaticConfiguration (no App Intents), no ClockHandKit, no file or network
//  access. If this shows red, the extension launches and renders, and a black
//  GIF widget points at our intent/provider code. If this is black too, the
//  problem is the extension launch, signing, or a stale WidgetKit cache.
//

import SwiftUI
import WidgetKit

struct TestEntry: TimelineEntry {
    let date: Date
}

struct TestProvider: TimelineProvider {
    func placeholder(in context: Context) -> TestEntry { TestEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (TestEntry) -> Void) {
        completion(TestEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TestEntry>) -> Void) {
        completion(Timeline(entries: [TestEntry(date: .now)], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

struct TestWidgetView: View {
    var entry: TestEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 4) {
            Text("Hello v\(version)")
                .font(.headline)
            Text(entry.date, style: .time)
                .font(.caption)
            Text(entry.date, style: .timer)
                .font(.caption2.monospacedDigit())
            Text("mode: \(String(describing: renderingMode))")
                .font(.caption2)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
    }
}

struct TestWidget: Widget {
    let kind = "GIFWidgetTest"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TestProvider()) { entry in
            TestWidgetView(entry: entry)
                .containerBackground(Color.red, for: .widget)
        }
        .configurationDisplayName("GIF Widget Test")
        .description("Red test tile. If this is black too, the widget extension is not rendering at all.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
