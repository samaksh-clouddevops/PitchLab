import SwiftUI
import PitchLabCore

/// Use the display's SwiftUI animation schedule, not a 60 Hz timer. Only the roll
/// samples the high-frequency clock; transport controls keep their existing cadence.
struct RollTimeline<Content: View>: View {
    let active: Bool
    var diagnostics: PracticeDiagnostics? = nil
    @ViewBuilder var content: () -> Content
    @AppStorage(PracticePerformance.preference) private var profile = PracticePerformance.maximum
    @StateObject private var meter = RollFrameMeter()

    var body: some View {
        TimelineView(.animation(minimumInterval: profile.minimumInterval, paused: !active)) { tick in
            content().onChange(of: tick.date) { _, _ in
                guard active else { return }
                if meter.enabled { meter.tick() }
                diagnostics?.tick()
            }
        }
        .onChange(of: active) { _, _ in meter.reset(); diagnostics?.breakFrameSequence() }
        .onChange(of: profile) { _, _ in meter.reset(); diagnostics?.reset() }
        .onDisappear { meter.reset(); diagnostics?.breakFrameSequence() }
    }
}

/// Opt in with -PitchLabFrameStats YES. Measures UI update intervals, not GPU presents.
private final class RollFrameMeter: ObservableObject {
    let enabled = UserDefaults.standard.bool(forKey: "PitchLabFrameStats")
    private var previous: Double?
    private var intervals = [Double]()

    func reset() {
        previous = nil
        intervals.removeAll(keepingCapacity: true)
    }

    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        defer { previous = now }
        guard let previous, now > previous else { return }
        intervals.append(now - previous)
        guard intervals.count >= 120 else { return }
        let ordered = intervals.sorted()
        let p95 = ordered[Int(ceil(Double(ordered.count) * 0.95)) - 1]
        print(String(format: "PitchLab roll: %.1f updates/s, p95 %.2f ms, max %.2f ms",
                     Double(ordered.count) / ordered.reduce(0, +), 1000 * p95, 1000 * (ordered.last ?? 0)))
        intervals.removeAll(keepingCapacity: true)
    }
}

/// StateObject's lazy initialization keeps geometry alive across transport and mic updates.
/// The caller keys this view by the analysis revision, phrase group and octave setting.
struct PracticeRoll: View {
    @MainActor private final class Selection: ObservableObject {
        private struct Key: Equatable {
            let revision: UUID
            let phrases: [String]
            let octaves: Bool
            let range: ClosedRange<Double>?
        }
        private static var recent: [(Key, PianoRollLayout)] = []
        let layout: PianoRollLayout
        private let song: SongAnalysis
        private let key: Key
        private let groupSize: Int

        init(_ song: SongAnalysis, _ revision: UUID, _ phrases: [PracticePhrase], _ groupSize: Int,
             _ octaves: Bool, _ range: ClosedRange<Double>?) {
            self.song = song
            self.groupSize = groupSize
            let key = Key(revision: revision, phrases: phrases.map(\.id), octaves: octaves, range: range)
            self.key = key
            if let hit = Self.recent.firstIndex(where: { $0.0 == key }) {
                let entry = Self.recent.remove(at: hit)
                Self.recent.append(entry)
                layout = entry.1
            } else {
                layout = Self.makeLayout(song, phrases, key)
                if groupSize > 0 { Self.remember(key, layout) }
            }
        }

        nonisolated private static func makeLayout(_ song: SongAnalysis, _ phrases: [PracticePhrase], _ key: Key) -> PianoRollLayout {
            PianoRollLayout(notes: phrases.flatMap(\.notes), pitchContour: song.pitch_contour,
                            techniqueMarkers: song.technique_markers ?? [], matchOctaves: key.octaves, selection: key.range)
        }

        private static func remember(_ key: Key, _ layout: PianoRollLayout) {
            recent.removeAll { $0.0 == key }
            recent.append((key, layout))
            if recent.count > 12 { recent.removeFirst() }
        }

        func preload(_ profile: PracticePerformance) async {
            guard let index = song.phrases.firstIndex(where: { $0.id == key.phrases.first }) else { return }
            let url = URL(fileURLWithPath: song.vocal_stem)
            for offset in profile.preloadOffsets {
                guard !Task.isCancelled else { return }
                let i = index + offset
                guard song.phrases.indices.contains(i) else { continue }
                let phrase = song.phrases[i]
                if i != index, groupSize > 0 {
                    let group = Array(song.phrases[i..<min(song.phrases.count, i + groupSize)])
                    let end = group.last?.end_time ?? phrase.end_time
                    let span = max(4, end - phrase.start_time + 0.8)
                    let next = Key(revision: key.revision, phrases: group.map(\.id), octaves: key.octaves,
                                   range: phrase.start_time...(phrase.start_time + span))
                    if !Self.recent.contains(where: { $0.0 == next }) {
                        let layout = await Task.detached(priority: .utility) { [song] in Self.makeLayout(song, group, next) }.value
                        guard !Task.isCancelled else { return }
                        Self.remember(next, layout)
                    }
                }
                guard phrase.end_time > phrase.start_time, phrase.duration <= 30 else { continue }
                let window = max(0, phrase.start_time - 0.15)...phrase.end_time
                guard (try? await VocalPreview.read(url, range: window)) != nil else { continue }
                for note in phrase.notes.prefix(24) where note.end_time > note.start_time {
                    guard !Task.isCancelled else { return }
                    let range = max(0, note.start_time - 0.15)...note.end_time
                    _ = try? await VocalPreview.read(url, range: range, within: window)
                }
            }
        }
    }

    @StateObject private var selection: Selection
    @AppStorage(PracticePerformance.preference) private var profile = PracticePerformance.maximum
    let diagnostics: PracticeDiagnostics?
    @ObservedObject var playback: PracticePlaybackController
    let trace: () -> PianoRollTrace
    let duration: Double
    let start: Double?
    let seek: (Double) -> Void

    init(song: SongAnalysis, revision: UUID, phrases: [PracticePhrase], groupSize: Int, octaves: Bool,
         playback: PracticePlaybackController, diagnostics: PracticeDiagnostics?, trace: @escaping () -> PianoRollTrace,
         duration: Double, start: Double?, seek: @escaping (Double) -> Void) {
        _selection = StateObject(wrappedValue: Selection(song, revision, phrases, groupSize, octaves, start.map { $0...($0 + duration) }))
        self.playback = playback
        self.diagnostics = diagnostics
        self.trace = trace
        self.duration = duration
        self.start = start
        self.seek = seek
    }

    var body: some View {
        RollTimeline(active: playback.isPlaying, diagnostics: diagnostics) {
            PianoRollView(layout: selection.layout, trace: trace(), currentTime: playback.displayTime(),
                          visibleDuration: duration, viewportStart: start, onSeek: seek)
        }
        .task(id: profile, priority: .utility) { await selection.preload(profile) }
    }
}