//
//  Diagnostics.swift
//  GIFWidgetExtension
//
//  Facts shown by the widget's Debug mode, so a device test can tell
//  "extension crashed" apart from "rendered but empty".
//

import Darwin
import Foundation
import SwiftUI
import UIKit

enum Diagnostics {
    /// Resident footprint of this process (what the ~30 MB widget limit counts).
    static func memoryFootprintMB() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "unknown (kr \(result))" }
        return String(format: "%.1f MB", Double(info.phys_footprint) / 1_048_576)
    }

    /// Repeats ClockHandKit's runtime steps (type lookup, JSON decode, ViewModifier
    /// cast) so a silent failure shows up as text. ClockHandKit returns the view
    /// unrotated when any step fails, which would leave the animation frozen.
    static func clockHandProbe() -> String {
        guard let type = _typeByName("9WidgetKit24_ClockHandRotationEffectV") else {
            return "FAIL type not found"
        }
        guard let decodable = type as? any Decodable.Type else {
            return "FAIL type not Decodable"
        }
        do {
            let data = try JSONEncoder().encode(ProbePayload())
            let value = try JSONDecoder().decode(decodable, from: data)
            return value is any ViewModifier ? "OK" : "FAIL not a ViewModifier"
        } catch {
            return "FAIL decode: \(error)"
        }
    }

    /// Same payload ClockHandKit 0.1.2 sends (period, timeZone, honorIdealizedDate, anchor).
    private struct ProbePayload: Encodable {
        enum CodingKeys: String, CodingKey {
            case period, timeZone, anchor, honorIdealizedDate
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(60.0, forKey: .period)
            try container.encode(TimeZone.current, forKey: .timeZone)
            try container.encode(false, forKey: .honorIdealizedDate)
            var anchor = container.nestedUnkeyedContainer(forKey: .anchor)
            try anchor.encode(0.5)
            try anchor.encode(0.5)
        }
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
