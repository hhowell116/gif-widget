//
//  AnimatedGIFView.swift
//  GIFWidgetExtension
//
//  Plays frames inside a widget without timeline reloads.
//
//  WidgetKit renders a static snapshot, but its private `_ClockHandRotationEffect`
//  (used by Apple's Clock widget) keeps rotating a view by the current time.
//  ClockHandKit rebuilds that effect so third-party widgets can use it on
//  iOS 26.1+ / 27.
//
//  Each frame is masked by an arc of a huge circle whose centre sits far below
//  the widget. The arcs for all frames tile the full 360 degrees, each sized by
//  that frame's delay. Rotating every mask once per loop sweeps the arcs past
//  the viewport one after another, so exactly one frame is visible at a time.
//  Technique from giljihun/KeyringWidget (MIT); the idea of driving frame
//  playback from timers comes from brycebostwick/WidgetAnimation (MIT).
//

import ClockHandKit
import SwiftUI

struct ArcShape: Shape {
    let startAngle: Double
    let endAngle: Double
    let radius: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(startAngle),
            endAngle: .degrees(endAngle),
            clockwise: false
        )
        return path
    }
}

struct AnimatedGIFView: View {
    let gif: DecodedGIF

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let span = max(width, height)
            // Large enough that the arc is effectively a straight wipe at widget scale.
            let radius = Double(span) * 50
            let total = max(gif.totalDuration, 0.05)
            let starts = gif.durations.reduce(into: [0.0]) { $0.append($0.last! + $1) }

            ZStack {
                ForEach(gif.frames.indices, id: \.self) { i in
                    let startAngle = starts[i] / total * 360
                    let endAngle = starts[i + 1] / total * 360

                    Image(uiImage: gif.frames[i])
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipped()
                        .mask(
                            ArcShape(startAngle: -endAngle, endAngle: -startAngle, radius: radius)
                                .stroke(style: StrokeStyle(lineWidth: span * 1.5, lineCap: .butt))
                                .frame(width: width, height: height)
                                .clockHandRotationEffect(period: .custom(total))
                                .offset(y: radius)
                        )
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }
}
