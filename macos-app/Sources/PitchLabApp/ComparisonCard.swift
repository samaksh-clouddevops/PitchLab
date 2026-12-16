import SwiftUI
import PitchLabCore

struct ComparisonCard: View {
    let comparison: GuidedComparison?
    let setupHint: String?
    let result: ScoreResult?
    let busy: Bool
    let start: () -> Void
    let advance: () -> Void
    let end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Hum, vowels & lyrics", systemImage: "waveform").font(.subheadline.bold())
            if let comparison {
                let step = comparison.step
                Text("Step \(step.rawValue + 1) of 5 · \(step.title) · \(Int(step.rate * 100))% speed").bold()
                Text(step.prompt)
                if result?.feltComfortable == false {
                    Text("Stop and rest. Choose a more comfortable key before trying again.")
                } else if let take = result?.comparison, take.groupID == comparison.id, take.step == step {
                    if take.commonNotes == 0 {
                        Text("Not enough shared notes. Check the microphone and use Try again to sing the whole selection from the start.")
                    } else if let report = take.report {
                        ComparisonReportView(report: report, count: take.commonNotes)
                    } else if let next = comparison.next {
                        Text("Shared notes so far: \(take.commonNotes). Use Try again to replace this step, or continue if comfortable.")
                        Button("Next: \(next.title)", action: advance).buttonStyle(.borderedProminent)
                            .disabled(busy)
                    }
                } else {
                    Text("Use Start practice to sing this step. Finish the selection and pause between steps if needed.")
                }
                Button("End comparison", action: end)
            } else {
                Text("Compare the same melody on a hum, ‘oo’, ‘ah’ and words at 80%, then words at full speed.")
                if let setupHint {
                    Text(setupHint).foregroundStyle(.secondary)
                } else {
                    Button("Set up comparison", action: start).disabled(busy)
                }
            }
            Text("Follow each prompt yourself. PitchLab measures pitch and timing, not the sounds you chose, your register or jaw position. Stop if uncomfortable.")
                .foregroundStyle(.secondary)
        }
        .font(.caption).fixedSize(horizontal: false, vertical: true)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary, lineWidth: 1))
    }
}

struct ComparisonReportView: View {
    let report: ComparisonReport
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(report.noteLabel) · \(count) shared note(s)").bold()
            Text(report.evidence)
            Text("**Try this:** \(report.exercise)")
            Text(report.goal).foregroundStyle(.secondary)
            Text("One take per prompt. Repeat to check the pattern; this doesn’t establish a cause.")
                .foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }
}