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
    /// Still under transparent overlay frames (wallpaper animations from My GIFs).
    var base: UIImage?
    /// Use the picture as the widget background too (edge to edge).
    var blend = false
    var error: String?
    var debugLines: [String] = []
}

struct GIFProvider: AppIntentTimelineProvider {
    /// Frame and memory caps. Widget extensions are killed at roughly 30 MB,
    /// and every decoded frame is held as a bitmap while WidgetKit archives the view.
    static let maxFrames = 72
    /// Decoded RGBA budget for all frames together; leaves room under the ~30 MB limit.
    static let memoryBudget = 18 * 1024 * 1024

    func placeholder(in context: Context) -> GIFEntry {
        GIFEntry(date: .now)
    }

    func snapshot(for configuration: SelectGIFIntent, in context: Context) async -> GIFEntry {
        // Gallery previews must be quick: no network here.
        await makeEntry(for: configuration, in: context, allowNetwork: false)
    }

    func timeline(for configuration: SelectGIFIntent, in context: Context) async -> Timeline<GIFEntry> {
        CacheMaintenance.runInWidget()
        // The animation runs from the clock-hand effect, so one entry is enough.
        // A clip that failed to download retries in 15 minutes.
        let entry = await makeEntry(for: configuration, in: context, allowNetwork: true)
        // A clip or animation code that is not ready yet (download failed, timed out) retries.
        let needsNetwork = configuration.gif?.clipID != nil || !(configuration.code ?? "").isEmpty
        let retry = entry.gif == nil && needsNetwork && entry.mode != .rotationTest
        return Timeline(entries: [entry], policy: retry ? .after(.now.addingTimeInterval(15 * 60)) : .never)
    }

    /// Never throws and never waits on the network for more than ~20 s in total.
    private func makeEntry(for configuration: SelectGIFIntent, in context: Context, allowNetwork: Bool) async -> GIFEntry {
        let mode = configuration.mode
        let quality = configuration.quality
        var entry = GIFEntry(date: .now, mode: mode)
        entry.blend = configuration.blend
        let codeText = configuration.code?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let recipe = codeText.isEmpty ? nil : AnimationRecipe(code: codeText)
        let usesCode = !codeText.isEmpty
        let clipID = usesCode ? nil : configuration.gif?.clipID
        let libraryID = usesCode ? nil : configuration.gif?.libraryID
        let photoID = usesCode ? nil : configuration.gif?.photoID
        let item = usesCode || clipID != nil || libraryID != nil || photoID != nil
            ? nil : GIFLibrary.item(id: configuration.gif?.id)
        entry.name = item?.displayName ?? configuration.gif?.title ?? ""

        // The widget's real pixel size (points x screen scale); the iPhone Duo's
        // unfolded screen has much larger widgets than a normal iPhone.
        let widgetPixels = FramePlan.widgetPixels(points: context.displaySize)
        var planLine: String?
        let maxFrames = mode == .still ? 1 : Self.maxFrames
        let targetFPS = mode == .still ? nil : quality.targetFPS

        let start = Date()
        var clipLine: String?
        if usesCode {
            if recipe == nil {
                entry.error = "Animation code not recognised. Copy it again from the app."
            } else if let recipe, mode != .rotationTest {
                do {
                    let (recipeItem, folder) = try await withTimeout(seconds: 25) {
                        try await RecipeRenderer.prepare(recipe, widgetPixels: widgetPixels, allowNetwork: allowNetwork)
                    }
                    let loaded = try LibraryLoader.load(
                        recipeItem, widgetPixels: widgetPixels, maxFrames: maxFrames,
                        memoryBudget: Self.memoryBudget, targetFPS: targetFPS, folder: folder
                    )
                    entry.gif = loaded.gif
                    entry.base = loaded.base
                    entry.name = recipeItem.title
                    planLine = "code: " + loaded.plan.summary + (loaded.base == nil ? "" : " + full-res base")
                } catch {
                    entry.error = "Animation code: \(error.localizedDescription)"
                }
            }
        } else if let photoID {
            if mode != .rotationTest {
                if let data = PhotoBridge.data(localIdentifier: photoID) {
                    let temp = Caches.directory("photo-gifs").appendingPathComponent("current.gif")
                    do {
                        try data.write(to: temp, options: .atomic)
                        let (gif, plan) = try GIFDecoder.decode(
                            url: temp, widgetPixels: widgetPixels, maxFrames: maxFrames,
                            memoryBudget: Self.memoryBudget, targetFPS: targetFPS
                        )
                        entry.gif = gif
                        planLine = "photos: " + plan.summary
                    } catch {
                        entry.error = error.localizedDescription
                    }
                } else {
                    entry.error = "Can't read it from Photos (\(PhotoBridge.statusLine))"
                }
            }
        } else if let libraryID {
            if mode != .rotationTest {
                if let libraryItem = LibraryStore.item(id: libraryID) {
                    do {
                        let loaded = try LibraryLoader.load(
                            libraryItem, widgetPixels: widgetPixels,
                            maxFrames: mode == .still ? 1 : Self.maxFrames, memoryBudget: Self.memoryBudget,
                            targetFPS: mode == .still ? nil : quality.targetFPS
                        )
                        entry.gif = loaded.gif
                        entry.base = loaded.base
                        planLine = loaded.plan.summary + (loaded.base == nil ? "" : " + full-res base")
                    } catch {
                        entry.error = error.localizedDescription
                    }
                } else {
                    entry.error = SharedContainer.resolved == nil
                        ? "My GIFs unavailable: App Group not reachable"
                        : "This item was deleted from My GIFs"
                }
            }
        } else if let clipID {
            if mode != .rotationTest {
                var catalog = CatalogClient.cached()
                if allowNetwork, catalog?.clips.contains(where: { $0.id == clipID }) != true {
                    catalog = await CatalogClient.fetch(timeout: 8)
                }
                if let clip = catalog?.clips.first(where: { $0.id == clipID }) {
                    do {
                        let result = try await withTimeout(seconds: 15) {
                            try await ClipFrames.load(
                                clip: clip, widgetPixels: widgetPixels,
                                memoryBudget: Self.memoryBudget, quality: quality, allowDownload: allowNetwork
                            )
                        }
                        entry.gif = mode == .still
                            ? DecodedGIF(frames: Array(result.gif.frames.prefix(1)), durations: [1])
                            : result.gif
                        planLine = result.plan.summary
                        clipLine = "clip \(clipID): \(result.cacheHit ? "cached" : "downloaded in \(result.downloadMs) ms")"
                    } catch {
                        entry.error = "clip: \(error.localizedDescription)"
                    }
                } else {
                    entry.error = catalog == nil ? "catalog not downloaded (offline?)" : "clip \(clipID) not in catalog"
                }
            }
        } else if let item, mode != .rotationTest {
            do {
                let (gif, plan) = try GIFDecoder.decode(
                    url: item.url,
                    widgetPixels: widgetPixels,
                    maxFrames: mode == .still ? 1 : Self.maxFrames,
                    memoryBudget: Self.memoryBudget,
                    targetFPS: mode == .still ? nil : quality.targetFPS
                )
                entry.gif = gif
                planLine = plan.summary
            } catch {
                entry.error = error.localizedDescription
            }
        } else if item == nil && clipID == nil && libraryID == nil && photoID == nil && !usesCode {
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
                "selected: \(configuration.gif?.id ?? "none") -> \(item?.url.lastPathComponent ?? (clipID == nil ? "nil" : "catalog clip"))",
            ]
            if let clipLine { lines.append(clipLine) }
            lines.append(SharedContainer.statusLine)
            lines.append(PhotoBridge.statusLine)
            if let gif = entry.gif {
                lines += [
                    "frames \(gif.frames.count)/\(gif.sourceFrameCount), failed \(gif.failedFrames)",
                    "frame px \(Int(gif.pixelSize.width))x\(Int(gif.pixelSize.height)), screen \(Int(FramePlan.screenScale))x",
                    // scale = frame long side / widget long side. ~1.00 means the content is
                    // shown at the on-screen size of this slot (so it lines up with the wallpaper).
                    String(
                        format: "widgetPx %dx%d, scale %.2f", Int(widgetPixels.width), Int(widgetPixels.height),
                        max(gif.pixelSize.width, gif.pixelSize.height) / max(max(widgetPixels.width, widgetPixels.height), 1)
                    ),
                    "plan: \(planLine ?? "n/a")",
                    String(
                        format: "quality %@, %.1f fps over %.2f s", quality.rawValue,
                        Double(gif.frames.count) / max(gif.totalDuration, 0.01), gif.totalDuration
                    ),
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

struct TimeoutError: LocalizedError {
    var errorDescription: String? { "timed out (will retry)" }
}

/// Runs `operation`, cancelling it after `seconds` so a timeline always returns.
/// Frames (UIImage) are not Sendable; they are handed back once, so box them.
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

func withTimeout<T>(seconds: Double, _ operation: @escaping () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: UncheckedBox<T>.self) { group in
        group.addTask { UncheckedBox(value: try await operation()) }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimeoutError()
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw TimeoutError() }
        return result.value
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
                ZStack {
                    if let base = entry.base {
                        Image(uiImage: base).resizable().interpolation(.high).fullColorInWidget().scaledToFill()
                    }
                    Image(uiImage: frame).resizable().interpolation(.high).fullColorInWidget().scaledToFill()
                }
            } else {
                MessageView(entry: entry)
            }
        case .animated:
            if let gif = entry.gif {
                AnimatedGIFView(gif: gif, base: entry.base)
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
    /// fullColor normally; accented = tinted Home Screen, vibrant = Lock Screen.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var modeName: String {
        switch renderingMode {
        case .fullColor: return "fullColor"
        case .accented: return "accented (tinted/clear Home Screen)"
        case .vibrant: return "vibrant"
        default: return "\(renderingMode)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("rendering: \(modeName)").lineLimit(2)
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
                .containerBackground(for: .widget) { WidgetBackground(entry: entry) }
        }
        .configurationDisplayName("GIF")
        .description("Loops a GIF on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
        // The GIF is the content; don't let the system swap the background out.
        .containerBackgroundRemovable(false)
    }
}

@main
struct GIFWidgetBundle: WidgetBundle {
    var body: some Widget {
        GIFWidget()
        TestWidget()
        CalibrationWidget()
    }
}

/// Widget background. With "Blend with wallpaper", the still picture (base or first
/// frame) is the background itself, so iOS shows no frame or backing colour around it.
struct WidgetBackground: View {
    var entry: GIFEntry

    var body: some View {
        if entry.blend, entry.mode == .animated || entry.mode == .still,
           let picture = entry.base ?? entry.gif?.frames.first {
            Image(uiImage: picture)
                .resizable()
                .interpolation(.high)
                .fullColorInWidget()
                .scaledToFill()
        } else {
            GIFWidgetView.background(for: entry.mode)
        }
    }
}
