import SwiftUI
import PitchLabCore

struct PracticeGuideView: View {
    let difficulty: SongDifficulty?
    let phrases: [PracticePhrase]
    let rate: Double
    let score: ScoreResult?
    let canPreview: Bool
    let onPreview: (NoteEvent) -> Void
    @State private var showTargets = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let score, score.comparison == nil, let lesson = score.lesson {
                Label("Last take · \(lesson.skill)", systemImage: "scope").font(.subheadline.bold())
                Text(score.feedback)
                Text("**Try this:** \(lesson.exercise)")
                Text("**Retry goal:** \(lesson.goal)")
                if let id = lesson.noteID, let note = phrases.flatMap(\.notes).first(where: { $0.id == id }) {
                    Button("Hear \(note.note_name) again", systemImage: "speaker.wave.2") { onPreview(note) }
                        .disabled(!canPreview)
                }
                Divider()
            }
            if let difficulty {
                DisclosureGroup("Song difficulty · \(difficulty.level.rawValue) (estimate)") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Range: \(difficulty.range) (\(difficulty.span) semitones)")
                        Text("Largest jump: \(difficulty.largestJump) semitones")
                        Text("Fastest four notes: \(difficulty.fastestRun, specifier: "%.1f") notes/s")
                        Text("Longest hold: \(difficulty.longestHold, specifier: "%.2f") s")
                        Text("Based on the original melody at full speed, not your vocal range or scoring level.")
                            .foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            } else {
                Text("Song difficulty unavailable · too few reliable notes.").foregroundStyle(.secondary)
            }
            DisclosureGroup("Is it my register, vowel or mouth opening?") {
                Text("Pitch and timing alone can’t tell. At a comfortable pitch, try a hum, the vowel alone, then the whole word. If only the word slips, slow down the consonant-to-vowel change. If the jump is hard even humming, try a comfortable octave. Don’t force a register or jaw position.")
                    .padding(.top, 4)
            }
            if let first = phrases.first {
                let targets = PracticeTarget.timeline(notes: phrases.flatMap(\.notes), from: first.start_time, rate: rate)
                DisclosureGroup(isExpanded: $showTargets) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("At \(Int((rate * 100).rounded()))% speed, enter at +seconds from the selection start and hold for the duration shown. Song times stay at original speed. Hz is the note center; follow the curve for pitch changes.")
                            .foregroundStyle(.secondary)
                        Text(canPreview ? "Click a note to hear the recording." : "Pause to hear individual notes.")
                        ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                            targetRow(target, number: index + 1)
                        }
                    }.padding(.top, 6)
                } label: {
                    Label("Pitch & timing · \(targets.count) notes", systemImage: "music.note.list")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary, lineWidth: 1))
    }

    private func targetRow(_ target: PracticeTarget, number: Int) -> some View {
        let note = target.note
        let hz = note.frequency_hz > 0 ? note.frequency_hz : note.target_frequency_hz
        return VStack(alignment: .leading, spacing: 3) {
            Divider()
            if target.gapBefore >= 0.01 {
                Text("Gap \(target.gapBefore, specifier: "%.2f") s").foregroundStyle(.secondary)
            }
            Button { onPreview(note) } label: {
                Label("\(number). \(note.note_name) · \(hz, specifier: "%.1f") Hz", systemImage: "speaker.wave.2")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderless).disabled(!canPreview)
            Text("Enter +\(target.start, specifier: "%.2f") s · Hold \(target.hold, specifier: "%.2f") s")
            Text("Song \(note.start_time, specifier: "%.2f")–\(note.end_time, specifier: "%.2f") s")
                .foregroundStyle(.secondary)
            if let results = score?.noteResults, results.indices.contains(number - 1), results[number - 1].id == target.id {
                let result = results[number - 1]
                if result.voicedFrameCount > 0 {
                    Text("Take: \(Int(result.pitchAccuracy))% in tune · \(Int(result.coverage))% heard")
                    if let delta = result.firstVoiceOffset {
                        let ms = Int((delta * 1000).rounded())
                        Text("First pitch: \(ms > 0 ? "+" : "")\(ms) ms in song time")
                            .help("Negative means early; positive means late. Measured before phrase alignment.")
                    }
                } else {
                    Text("Take: not heard")
                }
            }
        }.monospacedDigit()
    }
}