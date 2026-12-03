//
//  CalibrationWidget.swift
//  GIFWidgetExtension
//
//  "GIF Widget Calibration": a solid magenta tile with coloured corner squares.
//  The user places it where animations should go and screenshots the Home Screen;
//  the app finds the magenta areas to get each widget's exact pixel rectangle.
//  Full colour, no margins, so tinted Home Screens don't change the colours.
//

import SwiftUI
import WidgetKit

/// Shared with the app's detector (same values in App/Calibration.swift).
enum CalibrationPattern {
    static let fill = Color(red: 1, green: 0, blue: 1)
}

struct CalibrationEntry: TimelineEntry {
    let date: Date
}

struct CalibrationProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalibrationEntry { CalibrationEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (CalibrationEntry) -> Void) {
        completion(CalibrationEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalibrationEntry>) -> Void) {
        completion(Timeline(entries: [CalibrationEntry(date: .now)], policy: .never))
    }
}

struct CalibrationWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GeometryReader { geo in
            let corner = min(geo.size.width, geo.size.height) * 0.14
            ZStack {
                CalibrationPattern.fill
                VStack(spacing: 2) {
                    Text("CALIBRATION").font(.caption2.bold())
                    Text(familyName).font(.caption2)
                }
                .foregroundStyle(.white)
                // Corner squares, inset so the rounded widget corners don't clip them.
                ForEach(0 ..< 4, id: \.self) { i in
                    Rectangle()
                        .fill([Color.red, Color.green, Color.blue, Color.yellow][i])
                        .frame(width: corner, height: corner)
                        .position(
                            x: i % 2 == 0 ? corner * 1.2 : geo.size.width - corner * 1.2,
                            y: i < 2 ? corner * 1.2 : geo.size.height - corner * 1.2
                        )
                }
            }
        }
    }

    private var familyName: String {
        switch family {
        case .systemSmall: return "small"
        case .systemMedium: return "medium"
        case .systemLarge: return "large"
        default: return "\(family)"
        }
    }
}

struct CalibrationWidget: Widget {
    let kind = "GIFWidgetCalibration"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalibrationProvider()) { _ in
            CalibrationWidgetView()
                .containerBackground(for: .widget) { CalibrationPattern.fill }
        }
        .configurationDisplayName("GIF Widget Calibration")
        .description("Place where an animation should go, screenshot the Home Screen, import the screenshot in the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}
