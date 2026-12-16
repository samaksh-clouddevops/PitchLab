import SwiftUI
import PitchLabCore

struct TechniqueSetView: View {
    @StateObject private var player: ExercisePlayer<TechniqueDrill>
    @State private var previous: (date: Date, results: [TechniqueMeasurement])?
    @State private var storageMessage: String?
    @State private var saving = false
    @State private var saved = false
    let practice: () -> Void
    let back: () -> Void

    init(drill: TechniqueDrill, practice: @escaping () -> Void, back: @escaping () -> Void) {
        _player = StateObject(wrappedValue: ExercisePlayer(exercise: drill))
        self.practice = practice
        self.back = back
    }

    var body: some View {
        let drill = player.exercise
        let active = player.start != nil
        HStack {
            Text(drill.kind.rawValue + " · " + drill.notes.map(\.note_name).joined(separator: " → ")).font(.headline)
            Spacer()
            Text("±\(Int(drill.level.rawValue))¢ · \(drill.repetitions.count)/3")
        }
        Text(drill.prompt)
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { _ in
            let now = ProcessInfo.processInfo.systemUptime
            let time = player.start.map { min(drill.duration, max(0, now - $0)) } ?? 0
            VStack(alignment: .leading, spacing: 4) {
                PianoRollView(notes: drill.notes, pitchContour: [], liveUserContour: player.contour,
                              currentTime: time, visibleDuration: drill.duration, viewportStart: 0)
                    .frame(height: 154).allowsHitTesting(false)
                RelativeLevelTrace(frames: player.frames, drill: drill)
                Text(player.status(at: now, notes: drill.notes)).font(.headline)
            }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let message = player.message ?? storageMessage { Text(message).foregroundStyle(.orange) }
                if !active, let cue = drill.nextCue { Text(cue).bold() }
                if let previous, let last = previous.results.last {
                    Text("Previous set · \(previous.date.formatted()) · Last: \(summary(last, drill.kind))").foregroundStyle(.secondary)
                }
                ForEach(drill.repetitions.indices, id: \.self) { i in
                    Text("\(i + 1) · " + summary(drill.repetitions[i], drill.kind))
                }
                if drill.complete { Text("Compare 1 and 3. Try the song again when comfortable. This set doesn't change your song score.") }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            if active {
                Button("Stop and discard") { player.stop() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Other drills") { back() }
                Button("Hear demo") { player.begin(practice: false) }
                if !drill.repetitions.isEmpty && !saved { Button("Retry last") { player.retry() } }
                Spacer()
                if drill.complete {
                    Button(saved ? "Saved" : "Save set") { save(drill) }.disabled(saved)
                    Button("Practice phrase") { practice() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Practice · Mic on") { player.begin(practice: true) }.buttonStyle(.borderedProminent)
                }
            }
        }.disabled(saving)
        .task {
            do {
                previous = try await Task.detached(priority: .utility) {
                    try PracticeSessionStore().previousTechniqueSet(for: drill)
                }.value
            } catch { storageMessage = "Previous set unavailable." }
        }
        .onDisappear { player.stop() }
    }

    private func save(_ drill: TechniqueDrill) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Task.detached(priority: .utility) { try PracticeSessionStore().saveTechniqueSet(drill) }.value
                saved = true
                storageMessage = nil
            } catch { storageMessage = "Couldn't save this set. Try again." }
        }
    }

    private func summary(_ result: TechniqueMeasurement, _ kind: TechniqueDrill.Kind) -> String {
        var parts = [String(format: "%.0f%% in tune · %.0f%% heard", result.pitch, result.coverage)]
        if let gap = result.gapMS { parts.append(String(format: "%.0f ms pitch gap", gap)) }
        else if kind == .legato { parts.append("No internal pitch gap ≥120 ms") }
        if let drift = result.driftCents { parts.append(String(format: "%+.0f¢ drift", drift)) }
        else if kind == .steady { parts.append("Not enough continuous pitch to measure drift") }
        if let rise = result.riseDB, let fall = result.fallDB {
            parts.append(String(format: "Start → middle %+.1f dB · middle → end %+.1f dB", rise, fall))
        }
        if let entry = result.landingCents { parts.append(String(format: "Second entry %+.0f¢", entry)) }
        else if kind == .landing { parts.append("Second entry unclear") }
        if let rate = result.vibratoHz, let depth = result.vibratoDepth {
            parts.append(String(format: "Vibrato %.1f Hz ±%.0f¢", rate, depth))
        }
        return parts.joined(separator: " · ")
    }
}

private struct RelativeLevelTrace: View {
    let frames: [TechniqueFrame]
    let drill: TechniqueDrill

    var body: some View {
        HStack(spacing: 0) {
            Text("Level").font(.caption).frame(width: 54)
            Canvas { context, size in
                guard let start = drill.notes.first?.start_time, let end = drill.notes.last?.end_time else { return }
                let valid = frames.filter { $0.time >= start && $0.time < end && $0.power.isFinite && $0.power > 0 }
                guard let peak = valid.map(\.power).max() else { return }
                var path = Path()
                var previous = -1.0
                for frame in valid {
                    let db = max(-30, 10 * log10(frame.power / peak))
                    let point = CGPoint(x: size.width * CGFloat(frame.time / drill.duration), y: 2 - CGFloat(db / 30) * (size.height - 4))
                    if frame.time - previous > 0.06 { path.move(to: point) } else { path.addLine(to: point) }
                    previous = frame.time
                }
                context.stroke(path, with: .color(.teal), lineWidth: 2)
            }.background(.quaternary).help("Voiced level in dB relative to this repetition's loudest window. Shows the top 30 dB.")
        }.frame(height: 36)
    }
}