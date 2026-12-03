//
//  MyGIFs.swift
//  GIFWidget
//
//  My GIFs: imported GIFs and videos (Photos or Files) and wallpaper
//  animations, kept in the App Group so the widget can show them.
//

import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

@MainActor
final class MyGIFsModel: ObservableObject {
    @Published var items: [LibraryItem] = []
    @Published var status: String?
    @Published var busy = false

    var groupAvailable: Bool { SharedContainer.resolved != nil }

    func reload() {
        items = LibraryStore.all()
    }

    func delete(_ item: LibraryItem) {
        LibraryStore.delete(id: item.id)
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Imports GIF, video, or still image data.
    func importData(_ data: Data, suggestedName: String, typeHint: UTType?) async {
        busy = true
        defer { busy = false }
        do {
            let title = suggestedName.isEmpty ? "Imported \(Date().formatted(date: .abbreviated, time: .shortened))" : suggestedName
            if !groupAvailable {
                // No App Group: share through the GIF Widget album in Photos instead.
                status = try await importToPhotos(data, title: title, typeHint: typeHint)
            } else if data.starts(with: Array("GIF8".utf8)) {
                let (_, folder) = try LibraryStore.create(title: title, kind: .gif, frameDuration: 0.1)
                try data.write(to: folder.appendingPathComponent("source.gif"))
                status = "Imported GIF \"\(title)\" ✓"
            } else if typeHint?.conforms(to: .movie) == true || typeHint?.conforms(to: .video) == true {
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
                try data.write(to: temp)
                defer { try? FileManager.default.removeItem(at: temp) }
                let count = try await VideoImporter.importVideo(temp, title: title)
                status = "Imported video \"\(title)\" ✓ (\(count) frames)"
            } else if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.92) {
                let (_, folder) = try LibraryStore.create(title: title, kind: .frames, frameDuration: 1)
                try jpeg.write(to: folder.appendingPathComponent("000.jpg"))
                status = "Imported still image \"\(title)\" ✓"
            } else {
                status = "That file isn't a GIF, video, or image."
            }
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            status = "Import failed: \(error.localizedDescription)"
        }
        reload()
    }

    /// GIFs go in as they are; videos and images become GIFs (the widget reads GIFs from Photos).
    private func importToPhotos(_ data: Data, title: String, typeHint: UTType?) async throws -> String {
        if data.starts(with: Array("GIF8".utf8)) {
            try await PhotoBridge.saveGIF(data, title: title)
            return "Added \"\(title)\" to the GIF Widget album ✓ (pick it in the widget's Source)"
        }
        var frames: [UIImage] = []
        var frameDuration = 1.0
        if typeHint?.conforms(to: .movie) == true || typeHint?.conforms(to: .video) == true {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            try data.write(to: temp)
            defer { try? FileManager.default.removeItem(at: temp) }
            frames = try await VideoImporter.frames(temp, maxPixel: 720)
            frameDuration = 1 / VideoImporter.fps
        } else if let image = UIImage(data: data) {
            frames = [image]
        }
        guard !frames.isEmpty, let gif = PhotoBridge.gifData(frames: frames, frameDuration: frameDuration) else {
            return "That file isn't a GIF, video, or image."
        }
        try await PhotoBridge.saveGIF(gif, title: title)
        return "Added \"\(title)\" to the GIF Widget album as a GIF ✓ (\(frames.count) frames)"
    }

    func importFile(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            status = "Could not read \(url.lastPathComponent)."
            return
        }
        await importData(
            data,
            suggestedName: url.deletingPathExtension().lastPathComponent,
            typeHint: UTType(filenameExtension: url.pathExtension)
        )
    }
}

enum VideoImporter {
    static let fps = 12.0
    static let maxFrames = 36

    /// Up to 3 s of the video as JPEG frames (longest side up to 1280 px; the widget
    /// downsizes per widget when it loads them).
    /// Up to 3 s of the video as images (for the Photos GIF fallback).
    static func frames(_ url: URL, maxPixel: CGFloat) async throws -> [UIImage] {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let count = max(1, min(maxFrames, Int((duration.isFinite ? duration : 0) * fps)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        var images: [UIImage] = []
        for i in 0 ..< count {
            if let image = try? await generator.image(at: CMTime(seconds: Double(i) / fps, preferredTimescale: 600)).image {
                images.append(UIImage(cgImage: image))
            }
        }
        return images
    }

    static func importVideo(_ url: URL, title: String) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let count = max(1, min(maxFrames, Int((duration.isFinite ? duration : 0) * fps)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let tolerance = CMTime(value: 1, timescale: 48)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let (item, folder) = try LibraryStore.create(title: title, kind: .frames, frameDuration: 1 / fps)
        var written = 0
        for i in 0 ..< count {
            let time = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image,
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.9) else { continue }
            try data.write(to: folder.appendingPathComponent(String(format: "%03d.jpg", written)))
            written += 1
        }
        if written == 0 {
            LibraryStore.delete(id: item.id)
            throw GIFDecodeError.noFrames(title)
        }
        return written
    }
}

/// Section for the Widgets tab.
struct MyGIFsSection: View {
    @StateObject private var model = MyGIFsModel()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFiles = false

    var body: some View {
        Section {
            if !model.groupAvailable {
                Text("No shared folder with the widget on this install, so imports go to a \"GIF Widget\" album in Photos and the widget reads them from there (Source). Wallpaper animations also give a code to paste into the widget.")
                    .font(.footnote).foregroundStyle(.orange)
                Text(PhotoBridge.statusLine).font(.caption2).foregroundStyle(.secondary)
                Text(SharedContainer.statusLine).font(.caption2).foregroundStyle(.secondary)
            }
            PhotosPicker(selection: $pickerItem, matching: .any(of: [.images, .videos])) {
                Label("Import from Photos (GIF or video)", systemImage: "photo.badge.plus")
            }
            .disabled(model.busy)
            Button {
                showFiles = true
            } label: {
                Label("Import from Files", systemImage: "folder.badge.plus")
            }
            .disabled(model.busy)

            if model.busy { ProgressView() }
            if let status = model.status { Text(status).font(.footnote) }

            ForEach(model.items) { item in
                HStack(spacing: 14) {
                    LibraryThumbnail(item: item)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                        Text(kindLabel(item.kind)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { model.delete(item) } label: { Label("Delete", systemImage: "trash") }
                }
            }
        } header: {
            Text("My GIFs (\(model.items.count))")
        } footer: {
            Text("Pick these in the widget: Edit Widget > Source. Make wallpaper animations in Home > a wallpaper > Animate for widget.")
        }
        .onAppear { model.reload() }
        .onChange(of: pickerItem) { newItem in
            guard let newItem else { return }
            Task {
                let type = newItem.supportedContentTypes.first
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await model.importData(data, suggestedName: "", typeHint: type)
                } else {
                    model.status = "Could not load that item from Photos."
                }
                pickerItem = nil
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.gif, .movie, .video, .image]) { result in
            if case .success(let url) = result {
                Task { await model.importFile(url) }
            }
        }
    }

    private func kindLabel(_ kind: LibraryItem.Kind) -> String {
        switch kind {
        case .gif: return "GIF"
        case .frames: return "Video frames"
        case .overlay: return "Wallpaper animation"
        }
    }
}

private struct LibraryThumbnail: View {
    let item: LibraryItem
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .task { image = LibraryStore.thumbnail(for: item) }
    }
}

/// Saves a rendered animation where the widget can reach it: My GIFs (App Group) when
/// available, else the GIF Widget album in Photos. Returns a status line.
enum AnimationSaver {
    static func save(_ result: EffectRenderer.Result, title: String) async -> String {
        if SharedContainer.resolved != nil {
            do {
                let item = try EffectRenderer.save(result, title: title)
                WidgetCenter.shared.reloadAllTimelines()
                return "Saved \"\(item.title)\" to My GIFs ✓"
            } catch {
                return "Save failed: \(error.localizedDescription)"
            }
        }
        // No App Group: flatten to an animated GIF in Photos.
        let frames = result.isOverlay
            ? result.frames.map { overlay in
                DuoMaster.render(size: result.base.size) { _ in
                    result.base.draw(in: CGRect(origin: .zero, size: result.base.size))
                    overlay.draw(in: CGRect(origin: .zero, size: result.base.size))
                }
            }
            : result.frames
        guard let data = PhotoBridge.gifData(frames: frames, frameDuration: EffectRenderer.frameDuration(of: result)) else {
            return "Could not make a GIF."
        }
        do {
            try await PhotoBridge.saveGIF(data, title: title)
            WidgetCenter.shared.reloadAllTimelines()
            return "Saved \"\(title)\" to the GIF Widget album in Photos ✓ (no App Group). In the widget pick it under Source, or use the animation code (sharper)."
        } catch {
            return "Save failed: \(error.localizedDescription)"
        }
    }
}

/// Shows an animation code with a Copy button.
struct RecipeCodeView: View {
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Widget animation code").font(.subheadline.bold())
            Text(code).font(.caption.monospaced()).textSelection(.enabled)
            Button(copied ? "Copied ✓" : "Copy code") {
                UIPasteboard.general.string = code
                copied = true
            }
            .buttonStyle(.bordered)
            Text("Long-press the widget > Edit Widget > paste into Animation code. The widget downloads the wallpaper and makes the animation itself, so it works without file sharing.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12)))
    }
}
