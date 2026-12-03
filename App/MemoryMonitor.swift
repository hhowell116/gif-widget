//
//  MemoryMonitor.swift
//  GIFWidget
//
//  Samples this process's memory footprint (what iOS kills apps for) twice a second
//  and keeps the peak, shown in About > Diagnostics and read by the UI tests.
//

import Darwin
import Foundation

final class MemoryMonitor: @unchecked Sendable {
    static let shared = MemoryMonitor()

    private let lock = NSLock()
    private var peakBytes: UInt64 = 0
    private var timer: DispatchSourceTimer?

    /// True when launched by the UI tests (enables test-only buttons and labels).
    static var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-uitest") }

    func start() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        source.schedule(deadline: .now(), repeating: .milliseconds(500))
        source.setEventHandler { [weak self] in self?.sample() }
        source.resume()
        timer = source
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private func sample() {
        let now = Self.footprint()
        lock.lock()
        if now > peakBytes { peakBytes = now }
        lock.unlock()
    }

    var peakMB: Int {
        lock.lock()
        defer { lock.unlock() }
        return Int(peakBytes / 1_048_576)
    }

    var currentMB: Int { Int(Self.footprint() / 1_048_576) }
}
