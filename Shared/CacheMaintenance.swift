//
//  CacheMaintenance.swift
//  Shared by the app and the widget extension.
//
//  The widget keeps its own caches (clip frames, animation-code renders, Photos GIF
//  copies) that the app cannot reach. The widget prunes them itself: anything unused
//  for 14 days, and everything when the app asks (a token file in the App Group, if
//  there is one).
//

import Foundation

enum CacheMaintenance {
    static let widgetFolders = ["clips", "clip-downloads", "recipes", "recipe-sources", "photo-gifs"]
    static let maxAge: TimeInterval = 14 * 24 * 60 * 60
    private static let tokenName = "clear-widget-cache"

    /// App side: ask the widget to clear its caches on its next timeline.
    static func requestWidgetClear() -> Bool {
        guard let url = SharedContainer.resolved?.url.appendingPathComponent(tokenName) else { return false }
        return (try? Data(UUID().uuidString.utf8).write(to: url, options: .atomic)) != nil
    }

    /// Widget side: honour a clear request, then prune old entries.
    static func runInWidget() {
        let defaults = UserDefaults.standard
        if let url = SharedContainer.resolved?.url.appendingPathComponent(tokenName),
           let token = try? String(contentsOf: url, encoding: .utf8),
           token != defaults.string(forKey: "lastClearToken") {
            for folder in widgetFolders {
                try? FileManager.default.removeItem(at: Caches.root.appendingPathComponent(folder))
            }
            defaults.set(token, forKey: "lastClearToken")
        }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for folder in widgetFolders {
            let dir = Caches.root.appendingPathComponent(folder)
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
            for entry in entries {
                let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if modified < cutoff { try? FileManager.default.removeItem(at: entry) }
            }
        }
    }

    /// Size of some cache subfolders of this process.
    static func size(of folders: [String]) -> Int64 {
        folders.reduce(Int64(0)) { total, folder in
            let dir = Caches.root.appendingPathComponent(folder)
            guard let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return total }
            var sum: Int64 = 0
            for case let url as URL in files {
                sum += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            return total + sum
        }
    }

    static func clear(_ folders: [String]) {
        for folder in folders {
            try? FileManager.default.removeItem(at: Caches.root.appendingPathComponent(folder))
        }
    }
}
