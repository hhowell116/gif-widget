//
//  SelectGIFIntent.swift
//  GIFWidgetExtension
//
//  Widget configuration: long-press the widget > Edit Widget > GIF.
//

import AppIntents
import WidgetKit

struct GIFEntity: AppEntity {
    let id: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "GIF"
    static var defaultQuery = GIFQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(GIFLibrary.displayName(for: id))")
    }
}

struct GIFQuery: EntityQuery {
    func entities(for identifiers: [GIFEntity.ID]) async throws -> [GIFEntity] {
        let ids = Set(GIFLibrary.all.map(\.id))
        return identifiers.filter { ids.contains($0) }.map(GIFEntity.init(id:))
    }

    func suggestedEntities() async throws -> [GIFEntity] {
        GIFLibrary.all.map { GIFEntity(id: $0.id) }
    }

    func defaultResult() async -> GIFEntity? {
        GIFLibrary.all.first.map { GIFEntity(id: $0.id) }
    }
}

struct SelectGIFIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose GIF"
    static var description = IntentDescription("Pick which bundled GIF the widget loops.")

    @Parameter(title: "GIF")
    var gif: GIFEntity?
}
