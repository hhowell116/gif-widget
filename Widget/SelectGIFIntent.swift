//
//  SelectGIFIntent.swift
//  GIFWidgetExtension
//
//  Widget configuration: long-press the widget > Edit Widget > Source / Mode.
//

import AppIntents
import WidgetKit

/// A widget source: a bundled GIF (id = file name, unchanged from v0.1 so existing
/// widgets keep their choice) or a catalog clip (id = "clip:<catalog id>").
struct GIFEntity: AppEntity {
    let id: String
    var title: String

    static let clipPrefix = "clip:"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
    static var defaultQuery = GIFQuery()

    var clipID: String? {
        id.hasPrefix(Self.clipPrefix) ? String(id.dropFirst(Self.clipPrefix.count)) : nil
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: clipID == nil ? "Sample GIF (bundled)" as LocalizedStringResource : "Clip (downloads on first use)"
        )
    }

    static func bundled(_ item: GIFItem) -> GIFEntity {
        GIFEntity(id: item.id, title: item.displayName)
    }

    static func clip(_ clip: Catalog.VideoItem) -> GIFEntity {
        GIFEntity(id: clipPrefix + clip.id, title: clip.title)
    }
}

struct GIFQuery: EntityQuery {
    func entities(for identifiers: [GIFEntity.ID]) async throws -> [GIFEntity] {
        // Resolve offline from the cached catalog; a clip that left the catalog keeps its id.
        let clips = CatalogClient.cached()?.clips ?? []
        let bundled = GIFLibrary.all
        return identifiers.compactMap { id in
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
        return GIFLibrary.all.map(GIFEntity.bundled) + clips.map(GIFEntity.clip)
    }

    func defaultResult() async -> GIFEntity? {
        GIFLibrary.all.first.map(GIFEntity.bundled)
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

    @Parameter(title: "Mode", default: .animated)
    var mode: WidgetMode
}
