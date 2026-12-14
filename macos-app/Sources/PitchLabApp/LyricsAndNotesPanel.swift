import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import PitchLabCore

struct LyricsAndNotesPanel: View {
    let songTitle: String
    let artist: String
    let notes: [NoteEvent]
    let techniqueMarkers: [VocalTechniqueMarker]
    let songDuration: Double
    let currentTime: Double
    @Binding var lyricsText: String
    let onSeek: (Double) -> Void
    let onTranscribeLocally: () async throws -> String
    let onSyncSuppliedLyrics: (String) async throws -> String
    @State private var isEditingLyrics = true
    @State private var isSearchingLyrics = false
    @State private var isTranscribingLyrics = false
    @State private var hasCheckedInitialEnglishLyrics = false
    @State private var lyricsSearchMessage: String?
    @State private var lyricMatches: [LRCLIBTrack] = []

    private struct LRCLIBTrack: Decodable {
        let id: Int?
        let name: String?
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?

        var title: String { trackName ?? name ?? "Unknown track" }
        var lyrics: String? {
            let value = syncedLyrics ?? plainLyrics
            return value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
        }
        var hasSyncedLyrics: Bool { !(syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    }

    private struct LyricLine: Identifiable {
        let id: Int
        let time: Double
        let text: String
    }

    private var lyricLines: [LyricLine] {
        let rawLines = lyricsText.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return [] }
        let timed = rawLines.enumerated().compactMap { index, line -> LyricLine? in
            guard let range = line.range(of: #"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#, options: .regularExpression),
                  let stamp = line[range].dropFirst().dropLast().split(separator: ":").last,
                  let minutes = Int(line[range].dropFirst().dropLast().split(separator: ":").first ?? ""),
                  let seconds = Double(stamp) else { return nil }
            let content = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return LyricLine(id: index, time: Double(minutes * 60) + seconds, text: latinize(content))
        }
        if !timed.isEmpty { return timed.sorted { $0.time < $1.time } }
        let span = max(0.1, songDuration)
        return rawLines.enumerated().map { index, line in
            LyricLine(id: index, time: span * Double(index) / Double(max(1, rawLines.count)), text: latinize(lyricTextOnly(line)))
        }
    }

    private var editorLyrics: Binding<String> {
        Binding(
            get: { lyricsText.split(whereSeparator: \.isNewline).map { latinize(lyricTextOnly(String($0))) }.joined(separator: "\n") },
            set: { edited in
                let oldLines = lyricsText.split(whereSeparator: \.isNewline).map(String.init)
                let newLines = edited.components(separatedBy: .newlines)
                lyricsText = newLines.enumerated().map { index, text in
                    guard index < oldLines.count, let stamp = lrcStamp(in: oldLines[index]) else { return text }
                    return "\(stamp)\(text)"
                }.joined(separator: "\n")
            }
        )
    }

    private func lrcStamp(in line: String) -> String? {
        guard let range = line.range(of: #"^\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]"#, options: .regularExpression) else { return nil }
        return String(line[range])
    }

    private func lyricTextOnly(_ line: String) -> String {
        guard let stamp = lrcStamp(in: line) else { return line }
        return String(line.dropFirst(stamp.count)).trimmingCharacters(in: .whitespaces)
    }

    private func latinize(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        return latin.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private func markerTime(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func understandableMarkerDetail(_ marker: VocalTechniqueMarker) -> String {
        guard marker.kind.localizedCaseInsensitiveContains("vibrato"),
              let range = marker.detail.range(of: #"([0-9]+(?:\.[0-9]+)?)\s*Hz"#, options: .regularExpression),
              let value = Double(marker.detail[range].replacingOccurrences(of: "Hz", with: "").trimmingCharacters(in: .whitespaces)) else {
            return marker.detail
        }
        let count = Int(value.rounded())
        return "The pitch repeats its up-and-down movement about \(count) times per second; this may sound like vibrato."
    }

    private func noteNames(for line: LyricLine) -> [String] {
        guard !lyricLines.isEmpty, let index = lyricLines.firstIndex(where: { $0.id == line.id }) else { return [] }
        let previousMidpoint = index > 0 ? (lyricLines[index - 1].time + line.time) / 2 : 0
        let nextMidpoint = index + 1 < lyricLines.count ? (line.time + lyricLines[index + 1].time) / 2 : songDuration
        return notes.filter { $0.start_time >= previousMidpoint && $0.start_time < nextMidpoint }.map(\.note_name)
    }

    private var activeLineID: Int? {
        lyricLines.last(where: { $0.time <= currentTime })?.id
    }

    private var searchURL: URL {
        var components = URLComponents(string: "https://www.google.com/search")!
        let query = [songTitle, artist, "lyrics"].filter { !$0.isEmpty }.joined(separator: " ")
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Words & notes", systemImage: "text.book.closed")
                    .font(.headline)
                Spacer(minLength: 0)
                Button {
                    Task { await searchLyrics() }
                } label: {
                    if isSearchingLyrics {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Find lyrics", systemImage: "magnifyingglass")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isSearchingLyrics)
                .help("Search for lyrics that can sync to playback")
                Menu {
                    Button("Import timed lyrics (.lrc)…", systemImage: "doc.badge.plus") { importLyrics() }
                    Link("Find lyrics online", destination: searchURL)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton)
                .help("Import timed lyrics or search the web")
            }

            Text("Lyrics follow playback. Tap a line to jump to that moment.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if !techniqueMarkers.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Vocal moments", systemImage: "waveform.path")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(techniqueMarkers) { marker in
                                Button { onSeek(marker.start_time) } label: {
                                    HStack(alignment: .top, spacing: 7) {
                                        Image(systemName: "waveform.path.ecg").foregroundStyle(PitchLabDesign.secondaryAction)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(marker.label).font(.caption.weight(.medium))
                                            Text("\(markerTime(marker.start_time))–\(markerTime(marker.end_time)) · \(understandableMarkerDetail(marker))")
                                                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(7)
                                    .background(PitchLabDesign.secondaryAction.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .help("Jump to this vocal technique in the pitch timeline")
                            }
                        }
                    }
                    .frame(maxHeight: 100)
                }
            }

            Button {
                Task { await transcribeLocally() }
            } label: {
                if isTranscribingLyrics {
                    HStack(spacing: 7) { ProgressView().controlSize(.small); Text("Working locally…") }
                } else {
                    Label("Transcribe lyrics offline", systemImage: "waveform.badge.mic")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isTranscribingLyrics || isSearchingLyrics)
            .help("Use the local Whisper model to transcribe the vocal when lyrics cannot be found")

            if let lyricsSearchMessage {
                Text(lyricsSearchMessage)
                    .font(.caption)
                    .foregroundStyle(lyricMatches.isEmpty ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !lyricMatches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lyricMatches.enumerated()), id: \.offset) { _, match in
                        Button {
                            Task { await useLyrics(match) }
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(match.title).font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(match.artistName ?? "Unknown artist").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                Text(match.hasSyncedLyrics ? "SYNCED" : "PLAIN")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(match.hasSyncedLyrics ? PitchLabDesign.successAction : .secondary)
                            }
                            .padding(7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help("Use lyrics from LRCLIB")
                    }
                }
            }

            if isEditingLyrics || lyricsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                TextEditor(text: editorLyrics)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if lyricsText.isEmpty {
                            Text("Paste lyrics here. Non-Latin lyrics display in Roman letters…")
                                .font(.system(size: 13)).foregroundStyle(.tertiary)
                                .padding(.leading, 5).padding(.top, 8).allowsHitTesting(false)
                        }
                    }
                    .frame(minHeight: 95, maxHeight: 130)
                if !lyricsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Done editing") { isEditingLyrics = false }
                        .font(.caption).buttonStyle(.plain).foregroundStyle(.tint)
                }
            }
            if !lyricLines.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(lyricLines) { line in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.text)
                                        .font(.system(size: 13, weight: activeLineID == line.id ? .semibold : .regular))
                                        .foregroundStyle(activeLineID == line.id ? Color.accentColor : Color.primary.opacity(0.82))
                                    let melody = noteNames(for: line)
                                    Text(melody.isEmpty ? "♪  —" : "♪  " + melody.joined(separator: "  ·  "))
                                        .font(.system(size: 11, weight: .medium, design: .rounded).monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(activeLineID == line.id ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture { onSeek(line.time) }
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: activeLineID) { _, newValue in
                        if let newValue { withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(newValue, anchor: .center) } }
                    }
                }
                if !isEditingLyrics {
                    Button("Edit lyrics") { isEditingLyrics = true }
                        .font(.caption).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }

            if lyricLines.isEmpty {
                Divider()
                HStack {
                    Text("MELODY NOTES").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(notes.count) notes").font(.caption2).foregroundStyle(.tertiary)
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                            Button { onSeek(note.start_time) } label: {
                                HStack(spacing: 8) {
                                    Text(String(format: "%02d", index + 1)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).frame(width: 22, alignment: .trailing)
                                    Text(note.note_name).font(.system(size: 12, weight: .semibold, design: .rounded))
                                    Spacer()
                                    Text("\(note.duration.formatted(.number.precision(.fractionLength(1)))) sec")
                                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                }.padding(.horizontal, 5).padding(.vertical, 4)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background.secondary)
        .task {
            guard !hasCheckedInitialEnglishLyrics else { return }
            hasCheckedInitialEnglishLyrics = true
            if lyricsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await searchLyrics()
            }
        }
    }

    private func importLyrics() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "lrc") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import Lyrics"
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        lyricMatches = []
        let containsLRCStamps = text.split(whereSeparator: \.isNewline).contains { lrcStamp(in: String($0)) != nil }
        if containsLRCStamps {
            lyricsText = text
            lyricsSearchMessage = "Imported synced lyrics. Displaying them in Latin characters where needed."
            isEditingLyrics = false
        } else {
            Task { await syncSuppliedLyrics(text) }
        }
    }

    @MainActor
    private func searchLyrics() async {
        isSearchingLyrics = true
        lyricsSearchMessage = nil
        lyricMatches = []
        defer { isSearchingLyrics = false }

        var components = URLComponents(string: "https://lrclib.net/api/search")!
        let query = [songTitle, artist].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " ")
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else {
            lyricsSearchMessage = "Could not create the lyrics search request."
            return
        }

        do {
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("PitchLab macOS lyrics lookup", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
                lyricsSearchMessage = "Lyrics search is temporarily unavailable. Try again or import an .lrc file."
                return
            }
            let results = try JSONDecoder().decode([LRCLIBTrack].self, from: data)
                .filter { $0.lyrics != nil }
                .sorted { lhs, rhs in
                    let leftDistance = abs((lhs.duration ?? songDuration) - songDuration)
                    let rightDistance = abs((rhs.duration ?? songDuration) - songDuration)
                    if leftDistance != rightDistance { return leftDistance < rightDistance }
                    return lhs.hasSyncedLyrics && !rhs.hasSyncedLyrics
                }
            guard !results.isEmpty else {
                await transcribeLocally()
                return
            }
            lyricMatches = Array(results.prefix(4))
            lyricsSearchMessage = "Choose the matching recording. PitchLab keeps those lyrics and aligns plain text to the local vocal."
        } catch {
            await transcribeLocally()
        }
    }

    @MainActor
    private func useLyrics(_ match: LRCLIBTrack) async {
        guard let text = match.lyrics else { return }
        lyricMatches = []
        if match.hasSyncedLyrics {
            lyricsText = text
            lyricsSearchMessage = "Loaded synced lyrics from \(match.title). Displaying them in Latin characters where needed."
            isEditingLyrics = false
        } else {
            await syncSuppliedLyrics(text)
        }
    }

    @MainActor
    private func syncSuppliedLyrics(_ text: String) async {
        isTranscribingLyrics = true
        lyricsSearchMessage = "Keeping the selected lyrics and using local speech timing to align them…"
        defer { isTranscribingLyrics = false }
        do {
            lyricsText = try await onSyncSuppliedLyrics(text)
            lyricsSearchMessage = "Internet lyrics aligned to the vocal. Their wording is preserved."
            isEditingLyrics = false
        } catch {
            lyricsText = text
            lyricsSearchMessage = "Could not sync those lyrics locally; showing the selected wording with approximate line timing. (\(error.localizedDescription))"
            isEditingLyrics = false
        }
    }

    @MainActor
    private func transcribeLocally() async {
        isTranscribingLyrics = true
        lyricsSearchMessage = "Translating the vocal to English on this Mac and aligning words to playback…"
        defer { isTranscribingLyrics = false }
        do {
            let lrc = try await onTranscribeLocally()
            lyricsText = lrc
            lyricsSearchMessage = "English lyrics synced to the vocal. Review the words and edit any recognition errors."
            isEditingLyrics = false
        } catch {
            lyricsSearchMessage = "Could not create English lyrics locally: \(error.localizedDescription)"
        }
    }
}
