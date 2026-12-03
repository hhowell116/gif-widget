//
//  Breadcrumbs.swift
//  GIFWidget
//
//  A small log of what the app was doing (Documents/breadcrumbs.log, last 300 lines),
//  so after a crash or freeze it can be shared from About.
//

import Foundation

enum Breadcrumbs {
    static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("breadcrumbs.log")
    }

    private static let queue = DispatchQueue(label: "breadcrumbs")

    static func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            text += line
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > 300 { text = lines.suffix(300).joined(separator: "\n") }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func tail(_ count: Int = 12) -> String {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").suffix(count).joined(separator: "\n")
    }

    /// Last Live Photo export timings, for About.
    static var lastExport: String {
        get { UserDefaults.standard.string(forKey: "lastExport") ?? "none yet" }
        set { UserDefaults.standard.set(newValue, forKey: "lastExport") }
    }
}
