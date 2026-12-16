import SwiftUI
import PitchLabCore

struct ExpressionReviewView: View {
    let report: PerformanceExpression
    let retests: [TechniqueRetest]
    let play: (Double) -> Void
    let practice: (Int) -> Void
    let studio: (PerformanceExpression.Phrase) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("Compare how you shape each phrase. These estimates don't change your score. Missing measurements mean there wasn't enough clear evidence.")
                    .foregroundStyle(.secondary)
                if !retests.isEmpty {
                    Text("After Technique Studio · previous performance → this take").font(.headline)
                    Text("Same song settings and practiced notes. Changes may have other causes. Pitch gaps can also be tracking dropouts.")
                    ForEach(retests) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Phrase \(item.phrase + 1) · \(item.kind.rawValue) · \(item.notes)").bold()
                                replay(item.start)
                                Button("Practice phrase") { practice(item.phrase) }
                            }
                            if let coverage = item.coverage {
                                Text(String(format: "In-tune coverage %.1f%% → %.1f%% (%+.1f points)",
                                            coverage.before, coverage.after, coverage.after - coverage.before))
                            } else { Text("Need at least 60% pitch coverage on each practiced note in both takes.") }
                            if let metric = item.technique {
                                Text(techniqueLabel(item.kind) + String(format: ": %.1f → %.1f · lower is closer", metric.before, metric.after))
                            } else { Text("Not enough matching evidence for the technique measurement.").foregroundStyle(.secondary) }
                        }
                    }
                }
                ForEach(report.phrases) { phrase in
                    Divider()
                    HStack {
                        Text("Phrase \(phrase.id + 1)").font(.headline)
                        replay(phrase.start)
                        Spacer()
                        Button("Technique Studio…") { studio(phrase) }
                        Button("Practice phrase") { practice(phrase.id) }
                    }
                    if let dynamics = phrase.dynamics {
                        levels(dynamics)
                    } else {
                        Text("Dynamics unavailable: need matching voiced audio from both tracks.").foregroundStyle(.secondary)
                    }
                    ForEach(phrase.notes) { point in
                        observation(point)
                    }
                    if let rest = phrase.rest {
                        HStack {
                            replay(rest.lowerBound)
                            Text("\(rest.upperBound - rest.lowerBound, specifier: "%.1f") s rest in the melody. Try breathing here if it feels comfortable.")
                        }
                    }
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func techniqueLabel(_ kind: TechniqueDrill.Kind) -> String {
        switch kind {
        case .steady: "Drift difference from reference (¢)"
        case .landing: "Second note entry error (¢)"
        case .legato: "Longest pitch gap ≥120 ms (ms)"
        case .swell: "Phrase volume contrast difference (dB)"
        }
    }

    private func replay(_ time: Double) -> some View {
        Button(String(format: "Hear %d:%02d", Int(time) / 60, Int(time) % 60)) { play(max(0, time - 0.4)) }
            .controlSize(.small)
    }

    @ViewBuilder private func levels(_ dynamics: VocalDynamics) -> some View {
        let voice = dynamics.singer
        let reference = dynamics.reference
        Text("Volume change from start to end · You \(signed(voice.changeDB)) dB · Reference \(signed(reference.changeDB)) dB")
        Text("Contrast · You \(voice.contrastDB, specifier: "%.1f") dB · Reference \(reference.contrastDB, specifier: "%.1f") dB")
        if let own = voice.emphasisTime, let target = reference.emphasisTime {
            HStack {
                Text("Strongest emphasis · You")
                replay(own)
                Text("Reference")
                replay(target)
            }
        }
        if let suggestion = dynamics.suggestion {
            switch suggestion {
            case .build:
                Text("The reference builds more. Try starting softer and letting the phrase grow.")
            case .fade:
                Text("The reference fades more. Try tapering the last words while keeping the pitch steady.")
            case .gentlerBuild:
                Text("Your phrase builds more than the reference. Try a gentler rise in volume.")
            case .gentlerFade:
                Text("Your phrase fades more than the reference. Keep a little more volume on the last words.")
            case .moreContrast:
                Text("The reference has more contrast. Listen for the emphasized syllable and soften the notes around it.")
            }
        }
    }

    private func signed(_ db: Double) -> String { String(format: "%+.1f", db) }

    private func observation(_ point: PerformanceExpression.Observation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(point.note.note_name).bold()
                replay(point.note.start_time)
            }
            if let entry = point.entry {
                let side = entry.cents > 0 ? "above" : "below"
                let label = entry.overshot ? "Overshoot" : "Short of the interval"
                Text("\(label): started \(Int(abs(entry.cents).rounded()))¢ \(side) the reference, then settled. Try landing directly on the second pitch before adding a slide.")
            }
            if let drift = point.driftCents {
                Text("Pitch drift relative to the reference: \(String(format: "%+.0f", drift))¢ across the hold.")
                if abs(drift) >= 30 {
                    Text("Sustain this note gently on one vowel. Listen for the same pitch center at the end as at the start.")
                }
            }
            if let gap = point.gap {
                HStack {
                    replay(gap.lowerBound)
                    Text("No clear pitch for \(Int(((gap.upperBound - gap.lowerBound) * 1000).rounded())) ms while the reference continued. Listen for a break or a tracking dropout.")
                }
            }
            if point.vibrato != nil || point.referenceVibrato != nil {
                vibrato("Your vibrato", point.vibrato, start: point.note.start_time)
                vibrato("Reference vibrato", point.referenceVibrato, start: point.note.start_time)
            }
        }
    }

    @ViewBuilder private func vibrato(_ label: String, _ value: VibratoEstimate?, start: Double) -> some View {
        if let value {
            let delay = value.onset - start
            Text("\(label): \(value.rateHz, specifier: "%.1f") Hz · ±\(Int(value.depthCents.rounded()))¢ · starts ~\(delay, specifier: "%.2f") s in · \(Int((value.periodVariation * 100).rounded()))% cycle length variation")
        } else {
            Text("\(label): no reliable repeating pattern.").foregroundStyle(.secondary)
        }
    }
}