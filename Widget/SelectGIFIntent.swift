//
//  SelectGIFIntent.swift
//  GIFWidgetExtension
//
//  Widget configuration: long-press the widget > Edit Widget > Source / Mode.
//

import AppIntents
import Photos
import WidgetKit

/// A widget source: a bundled GIF (id = file name, unchanged from v0.1 so existing
/// widgets keep their choice), a catalog clip (id = "clip:<catalog id>"), or an item
/// from My GIFs in the App Group (id = "lib:<library id>").
struct GIFEntity: AppEntity {
    let id: String
    var title: String

    static let clipPrefix = "clip:"
    static let libraryPrefix = "lib:"
    static let photoPrefix = "photo:"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
    static var defaultQuery = GIFQuery()

    var clipID: String? {
        id.hasPrefix(Self.clipPrefix) ? String(id.dropFirst(Self.clipPrefix.count)) : nil
    }

    var libraryID: String? {
        id.hasPrefix(Self.libraryPrefix) ? String(id.dropFirst(Self.libraryPrefix.count)) : nil
    }

    var photoID: String? {
        id.hasPrefix(Self.photoPrefix) ? String(id.dropFirst(Self.photoPrefix.count)) : nil
    }

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource
        if libraryID != nil {
            subtitle = "My GIFs"
        } else if photoID != nil {
            subtitle = "My GIFs (Photos album)"
        } else if clipID != nil {
            subtitle = "Clip (downloads on first use)"
        } else {
            subtitle = "Sample GIF (bundled)"
        }
        return DisplayRepresentation(title: "\(title)", subtitle: subtitle)
    }

    static func bundled(_ item: GIFItem) -> GIFEntity {
        GIFEntity(id: item.id, title: item.displayName)
    }

    static func clip(_ clip: Catalog.VideoItem) -> GIFEntity {
        GIFEntity(id: clipPrefix + clip.id, title: clip.title)
    }

    static func photo(_ asset: PHAsset) -> GIFEntity {
        GIFEntity(id: photoPrefix + asset.localIdentifier, title: PhotoBridge.title(of: asset))
    }

    static func library(_ item: LibraryItem) -> GIFEntity {
        GIFEntity(id: libraryPrefix + item.id, title: item.title)
    }
}

struct GIFQuery: EntityQuery {
    func entities(for identifiers: [GIFEntity.ID]) async throws -> [GIFEntity] {
        // Resolve offline from the cached catalog; a clip that left the catalog keeps its id.
        let clips = CatalogClient.cached()?.clips ?? []
        let bundled = GIFLibrary.all
        let library = LibraryStore.all()
        return identifiers.compactMap { id in
            if id.hasPrefix(GIFEntity.photoPrefix) {
                let localID = String(id.dropFirst(GIFEntity.photoPrefix.count))
                let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject
                return asset.map(GIFEntity.photo) ?? GIFEntity(id: id, title: "Photos item")
            }
            if id.hasPrefix(GIFEntity.libraryPrefix) {
                let libraryID = String(id.dropFirst(GIFEntity.libraryPrefix.count))
                return library.first { $0.id == libraryID }.map(GIFEntity.library)
                    ?? GIFEntity(id: id, title: "Deleted item")
            }
            if id.hasPrefix(GIFEntity.clipPrefix) {
                let clipID = String(id.dropFirst(GIFEntity.clipPrefix.count))
                return clips.first { $0.id == clipID }.map(GIFEntity.clip)
                    ?? GIFEntity(id: id, title: clipID)
            }
            return bundled.first { $0.id == id }.map(GIFEntity.bundled)
        }
    }

    func suggestedEntities() async throws -> [GIFEntity] {
        let clips = await CatalogClient.fetch(timeout: 8)?.clips ?? []
        return LibraryStore.all().map(GIFEntity.library)
            + PhotoBridge.assets().map(GIFEntity.photo)
            + GIFLibrary.all.map(GIFEntity.bundled)
            + clips.map(GIFEntity.clip)
    }

    func defaultResult() async -> GIFEntity? {
        GIFLibrary.all.first.map(GIFEntity.bundled)
    }
}

/// Frame rate vs resolution within the widget's memory budget.
enum WidgetQuality: String, AppEnum {
    case smooth
    case balanced
    case sharp

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Quality"
    static var caseDisplayRepresentations: [WidgetQuality: DisplayRepresentation] = [
        .smooth: "Smooth (24 fps, softer)",
        .balanced: "Balanced (15 fps)",
        .sharp: "Sharp (fewer frames)",
    ]

    /// Minimum frame rate to keep; nil = resolution first.
    var targetFPS: Double? {
        switch self {
        case .smooth: return 24
        case .balanced: return 15
        case .sharp: return nil
        }
    }

    /// Steady sampling rate for video clips.
    var clipFPS: Double {
        targetFPS ?? 12
    }
}

enum WidgetMode: String, AppEnum {
    case animated
    case still
    case rotationTest
    case debug

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"
    static var caseDisplayRepresentations: [WidgetMode: DisplayRepresentation] = [
        .animated: "Animated",
        .still: "Static first frame",
        .rotationTest: "Rotation test",
        .debug: "Debug",
    ]
}

struct SelectGIFIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose GIF"
    static var description = IntentDescription("Pick a sample GIF or a catalog clip for the widget to loop.")

    // Property name kept from v0.1 so existing widgets keep their selection.
    @Parameter(title: "Source")
    var gif: GIFEntity?

    /// Edge to edge: the picture is also the widget background, so no frame or
    /// backing colour shows around it and it blends into the wallpaper.
    /// Wallpaper animation code from the app (works without file sharing): the widget
    /// re-creates the animation itself. Overrides Source when filled in.
    @Parameter(title: "Animation code")
    var code: String?

    @Parameter(title: "Blend with wallpaper", default: true)
    var blend: Bool

    @Parameter(title: "Quality", default: .balanced)
    var quality: WidgetQuality

    @Parameter(title: "Mode", default: .animated)
    var mode: WidgetMode
}
