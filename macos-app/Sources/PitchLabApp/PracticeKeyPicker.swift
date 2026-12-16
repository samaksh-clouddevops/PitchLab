import SwiftUI
import PitchLabCore

struct PracticeKeyPicker: View {
    let original: SongAnalysis
    let profile: UserVocalProfile
    let current: Int
    let goal: Int
    let streak: Int
    let next: Int?
    let matchOctaves: Bool
    let busy: Bool
    let preview: (Int) -> Void
    let stopPreview: () -> Void
    let apply: (Int, Int) -> Void
    let stay: () -> Void
    @State private var draft: Int
    @State private var destination: Int

    init(original: SongAnalysis, profile: UserVocalProfile, current: Int, goal: Int, streak: Int,
         next: Int?, matchOctaves: Bool, busy: Bool, preview: @escaping (Int) -> Void,
         stopPreview: @escaping () -> Void, apply: @escaping (Int, Int) -> Void, stay: @escaping () -> Void) {
        self.original = original
        self.profile = profile
        self.current = current
        self.goal = goal
        self.streak = streak
        self.next = next
        self.matchOctaves = matchOctaves
        self.busy = busy
        self.preview = preview
        self.stopPreview = stopPreview
        self.apply = apply
        self.stay = stay
        _draft = State(initialValue: current)
        _destination = State(initialValue: goal)
    }

    private func label(_ steps: Int) -> String {
        let name = PracticeKey.name(original.estimated_key, steps: steps) ?? "Key unknown"
        return steps == 0 ? "\(name) (original)" : "\(name) (\(steps > 0 ? "+" : "")\(steps))"
    }

    private func range(_ steps: Int) -> String {
        let scale = PracticeKey.ratio(steps)
        let low = FrequencyNote.from(hz: original.vocal_range.min_hz * scale)
        let high = FrequencyNote.from(hz: original.vocal_range.max_hz * scale)
        return "\(low.noteName)–\(high.noteName)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Practice key").font(.headline)
            Text("Recording: \(label(0)) · \(range(0))").foregroundStyle(.secondary)
            Stepper("\(label(draft)) · \(range(draft))", value: $draft, in: PracticeKey.offsets)
                .help("Move the whole song by one semitone per step.")
            HStack {
                Button("Preview vocal") { preview(draft) }
                Button("Reset to original") { draft = 0 }
                if busy { ProgressView().controlSize(.small) }
            }
            if let suggested = PracticeKey.suggestion(range: original.vocal_range, profile: profile) {
                Button("Use range suggestion: \(label(suggested))") { draft = suggested }
            } else {
                Text(profile.isCalibrated
                     ? "No key within ±4 semitones fits both ends of your measured comfort range. Check both low and high notes."
                     : "Calibrate your voice in Vocal Profile for a starting key suggestion.")
                    .foregroundStyle(.secondary)
            }
            Picker("Goal", selection: $destination) {
                ForEach(PracticeKey.offsets, id: \.self) { Text(label($0)).tag($0) }
            }
            Text("Shifts aim to preserve the singer’s vowel sound. Applying a different key clears the current take, not saved scores.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Apply key and goal") { apply(draft, destination) }.buttonStyle(.borderedProminent)
            if current != goal && draft == current && destination == goal {
                Divider()
                if let next {
                    Text("Did all three takes feel comfortable?").font(.headline)
                    HStack {
                        Button("Yes, try \(label(next))") { apply(next, goal) }
                        Button("Stay here", action: stay)
                        let back = current - (next - current)
                        if PracticeKey.offsets.contains(back) {
                            Button("Step back") { apply(back, goal) }.help(label(back))
                        }
                    }
                } else if matchOctaves {
                    Text("Turn off other-octave matching in Settings to earn a key suggestion.")
                } else {
                    Text("\(streak)/\(KeyProgress.required) consecutive takes. Sing every note at the same speed and key with 85% pitch, 85% coverage and 80% timing. You decide when to move.")
                }
            }
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
        .frame(width: 380, alignment: .leading).padding(18)
        .disabled(busy)
        .onChange(of: draft) { _, _ in stopPreview() }
        .onDisappear(perform: stopPreview)
    }
}