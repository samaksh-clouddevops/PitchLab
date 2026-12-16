import Darwin
import SwiftUI
import PitchLabCore

struct PerformanceSettings: View {
    @AppStorage(PracticePerformance.preference) private var profile = PracticePerformance.maximum
    @AppStorage("pitchlab.practice.diagnostics") private var enabled = false

    var body: some View {
        Picker("Performance profile", selection: $profile) {
            ForEach(PracticePerformance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Toggle("Practice diagnostics", isOn: $enabled)
    }
}

/// Not observable: arrivals must not invalidate the workspace. Only the panel
/// takes a snapshot, once per second while it is visible.
@MainActor final class PracticeDiagnostics {
    private var previous: Double?
    private(set) var frames = TimingWindow()
    private(set) var pitch = TimingWindow()

    func reset() {
        previous = nil
        frames = TimingWindow()
        pitch = TimingWindow()
    }

    func breakFrameSequence() { previous = nil }

    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if let previous, now > previous { frames.record(now - previous) }
        previous = now
    }

    func delivered(sampleTime: Double) {
        pitch.record(ProcessInfo.processInfo.systemUptime - sampleTime)
    }
}

struct DiagnosticsPanel: View {
    let metrics: PracticeDiagnostics
    let audio: AudioEngineManager
    @State private var display = "Measuring…"
    @State private var input = ""
    @State private var memory = ""

    var body: some View {
        HStack(spacing: 16) {
            Text(display)
            Text(input)
            Text(memory)
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.vertical, 3)
        .help("Rolling 95th percentiles (up to 240 samples). UI updates are not GPU presents. Pitch age includes the analysis window and voice gate. RSS is app resident memory.")
        .task {
            while !Task.isCancelled {
                let cache = await VocalPreview.statistics()
                let queue = await audio.pitchStatistics()
                guard !Task.isCancelled else { return }
                if let interval = metrics.frames.stats, interval.mean > 0 {
                    display = String(format: "Roll %.1f/s · p95 %.1f ms · max %.1f ms",
                                     1 / interval.mean, 1000 * interval.p95, 1000 * interval.max)
                } else { display = "Roll —" }
                if let queue {
                    let wait = milliseconds(queue.wait)
                    input = "Queue p95 \(wait) · \(queue.dropped) dropped · Pitch p95 \(milliseconds(metrics.pitch))"
                } else { input = "Mic idle" }
                let size = String(format: "%.1f/%d MiB", Double(cache.used) / 1048576, cache.limit / 1048576)
                memory = "RSS \(residentMemory()) · Preview \(size) · \(cache.hits) hits / \(cache.loads) loads"
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private func milliseconds(_ window: TimingWindow) -> String {
        guard let stats = window.stats else { return "—" }
        return String(format: "%.1f ms", 1000 * stats.p95)
    }

    private func residentMemory() -> String {
        var info = mach_task_basic_info()
        let words = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(words)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? "\(info.resident_size / 1048576) MiB" : "—"
    }
}