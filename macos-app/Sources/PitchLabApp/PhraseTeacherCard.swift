import Foundation
import SwiftUI
import PitchLabCore

struct PhraseTeacherLesson: Decodable {
    let overview: String
    let listen_for: String
    let practice_step: String
    let evidence_note: String
    let model: String
    let local_only: Bool
}

struct PhraseTeacherCard: View {
    let phrase: PracticePhrase
    let phraseNumber: Int
    let markers: [VocalTechniqueMarker]
    let bpm: Double?
    let onSeek: (Double) -> Void
    let onGenerate: () async throws -> PhraseTeacherLesson

    @State private var lesson: PhraseTeacherLesson?
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var isExpanded = true

    private var noteSequence: String {
        let names = phrase.notes.map(\.note_name)
        guard names.count > 12 else { return names.joined(separator: " · ") }
        return names.prefix(12).joined(separator: " · ") + " · …"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Notes in this phrase", systemImage: "music.note")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(noteSequence).font(.system(size: 12, weight: .medium, design: .rounded)).textSelection(.enabled)
                    }

                    if !markers.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Detected vocal moments").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(markers) { marker in
                                Button {
                                    onSeek(marker.start_time)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "waveform.path.ecg")
                                        Text(marker.label).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text(String(format: "%0.1fs", marker.start_time - phrase.start_time))
                                            .monospacedDigit()
                                    }
                                    .font(.caption)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(PitchLabDesign.secondaryAction)
                                .help("Jump to this measured vocal moment")
                            }
                        }
                    }

                    if let lesson {
                        lessonText("Phrase", text: lesson.overview, symbol: "text.quote")
                        lessonText("Listen for", text: lesson.listen_for, symbol: "ear")
                        lessonText("Try this", text: lesson.practice_step, symbol: "figure.mind.and.body")
                        Text(lesson.evidence_note)
                            .font(.caption2).foregroundStyle(.secondary)
                        Label("Generated on this Mac · \(lesson.model)", systemImage: "desktopcomputer")
                            .font(.caption2).foregroundStyle(.tertiary)
                    } else {
                        Button {
                            Task { await generate() }
                        } label: {
                            if isGenerating {
                                HStack(spacing: 7) { ProgressView().controlSize(.small); Text("Preparing phrase lesson…") }
                            } else {
                                Label("Ask local AI teacher", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(PitchLabDesign.accent)
                        .disabled(isGenerating || phrase.notes.isEmpty)
                        Text("Uses this phrase’s measured notes and vocal markers. Audio stays on this Mac.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    if let errorMessage {
                        Text(errorMessage).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "graduationcap.fill").foregroundStyle(PitchLabDesign.accent)
                    Text("Phrase lesson · \(phraseNumber)").font(.subheadline.weight(.semibold))
                    Spacer()
                    if let bpm { Text("\(Int(bpm.rounded())) BPM").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
            .tint(.primary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary, lineWidth: 1))
    }

    private func lessonText(_ title: String, text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(PitchLabDesign.accent).frame(width: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @MainActor
    private func generate() async {
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }
        do { lesson = try await onGenerate() }
        catch { errorMessage = error.localizedDescription }
    }
}

enum PhraseTeacherService {
    static func generate(evidence: Data, python: URL, environment: [String: String], script: URL) async throws -> PhraseTeacherLesson {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = python
            process.environment = environment
            process.arguments = [script.path]
            let input = Pipe()
            let output = Pipe()
            let error = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = error
            try process.run()
            input.fileHandleForWriting.write(evidence)
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            let outputData = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = error.fileHandleForReading.readDataToEndOfFile()
            guard process.terminationStatus == 0 else {
                let detail = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                throw NSError(domain: "PitchLabPhraseTeacher", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: detail?.isEmpty == false ? detail! : "The local phrase teacher could not generate a lesson."])
            }
            return try JSONDecoder().decode(PhraseTeacherLesson.self, from: outputData)
        }.value
    }
}
