import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import PitchLabCore

private enum Destination: String, CaseIterable, Identifiable {
    case home = "Home"
    case library = "Songs"
    case practice = "Practice"
    case progress = "Progress"
    case profile = "Vocal Profile"
    case settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: "house"
        case .library: "music.note.list"
        case .practice: "waveform"
        case .progress: "chart.xyaxis.line"
        case .profile: "person.crop.circle"
        case .settings: "gearshape"
        }
    }
}

private enum PracticeSidebarTab: String, CaseIterable, Identifiable {
    case lesson = "Lesson"
    case lyrics = "Lyrics"
    var id: String { rawValue }
}

private struct AudioSettingsView: View {
    let onInputChange: (String?) throws -> Void
    let onOutputChange: (String?) throws -> Void
    @AppStorage("pitchlab.audioInputUID") private var inputUID = ""
    @AppStorage("pitchlab.audioOutputUID") private var outputUID = ""
    @State private var devices: [AudioDeviceDescriptor] = []
    @State private var errorMessage: String?

    private var inputDevices: [AudioDeviceDescriptor] { devices.filter(\.hasInput) }
    private var outputDevices: [AudioDeviceDescriptor] { devices.filter(\.hasOutput) }

    var body: some View {
        Form {
            Section("Audio input") {
                Picker("Microphone", selection: $inputUID) {
                    Text("System default").tag("")
                    ForEach(inputDevices) { device in Text(device.name).tag(device.id) }
                }
                Text("Used for live pitch tracking while you sing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Audio output") {
                Picker("Playback device", selection: $outputUID) {
                    Text("System default").tag("")
                    ForEach(outputDevices) { device in Text(device.name).tag(device.id) }
                }
                Text("Used for song playback and synced metronome clicks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let errorMessage {
                Section { Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            if devices.isEmpty {
                Section { Text("No audio devices were found. Check macOS Sound settings and refresh.").foregroundStyle(.secondary) }
            }
            Section {
                Button("Refresh devices", systemImage: "arrow.clockwise") { refreshDevices() }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshDevices()
            do { try onInputChange(inputUID.isEmpty ? nil : inputUID) }
            catch { errorMessage = error.localizedDescription }
            do { try onOutputChange(outputUID.isEmpty ? nil : outputUID) }
            catch { errorMessage = error.localizedDescription }
        }
        .onChange(of: inputUID) { _, value in
            do {
                try onInputChange(value.isEmpty ? nil : value)
                errorMessage = nil
            } catch { errorMessage = error.localizedDescription }
        }
        .onChange(of: outputUID) { _, value in
            do {
                try onOutputChange(value.isEmpty ? nil : value)
                errorMessage = nil
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func refreshDevices() {
        devices = AudioDeviceManager.devices().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if !inputUID.isEmpty, !inputDevices.contains(where: { $0.id == inputUID }) { inputUID = "" }
        if !outputUID.isEmpty, !outputDevices.contains(where: { $0.id == outputUID }) { outputUID = "" }
    }
}

private struct AnalysisProgressEvent: Decodable, Sendable {
    let stage: String
    let message: String
    let percent: Int?
}

private struct SongAnalysisProgressView: View {
    let stage: String
    let message: String
    let separationProgress: Double?
    @State private var animate = false

    private let steps: [(id: String, title: String, symbol: String)] = [
        ("prepare", "Prepare audio", "waveform"),
        ("separation", "Isolate the vocal", "person.wave.2"),
        ("pitch", "Trace the melody", "point.topleft.down.curvedto.point.bottomright.up"),
        ("notes", "Detect notes", "music.note"),
        ("structure", "Build practice phrases", "text.alignleft"),
        ("context", "Estimate scale & tempo", "metronome")
    ]

    private var stageIndex: Int { steps.firstIndex(where: { $0.id == stage }) ?? 0 }
    private var overallProgress: Double {
        if stage == "complete" { return 1 }
        if stage == "separation", let separationProgress {
            return (1 + separationProgress) / Double(steps.count)
        }
        return Double(stageIndex) / Double(steps.count)
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.32)).ignoresSafeArea()
            HStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 28).fill(
                        LinearGradient(colors: [PitchLabDesign.accent.opacity(0.16), PitchLabDesign.secondaryAction.opacity(0.13)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    Circle().stroke(PitchLabDesign.accent.opacity(0.12), lineWidth: 1).frame(width: 190, height: 190).scaleEffect(animate ? 1.18 : 0.82).opacity(animate ? 0.2 : 0.7)
                    Circle().stroke(PitchLabDesign.secondaryAction.opacity(0.18), lineWidth: 1).frame(width: 142, height: 142).scaleEffect(animate ? 0.86 : 1.08).opacity(animate ? 0.65 : 0.2)
                    Circle().fill(.white.opacity(0.82)).frame(width: 94, height: 94).shadow(color: PitchLabDesign.accent.opacity(0.18), radius: 24)
                    Image(systemName: "waveform").font(.system(size: 40, weight: .medium)).foregroundStyle(PitchLabDesign.accent)
                        .symbolEffect(.pulse, isActive: true)
                    HStack(alignment: .center, spacing: 4) {
                        ForEach(0..<5) { index in
                            Capsule().fill(index.isMultiple(of: 2) ? PitchLabDesign.accent : PitchLabDesign.secondaryAction)
                                .frame(width: 4, height: CGFloat([13, 23, 34, 21, 12][index]))
                                .scaleEffect(y: animate ? 0.48 : 1, anchor: .center)
                                .animation(.easeInOut(duration: 0.62).repeatForever().delay(Double(index) * 0.08), value: animate)
                        }
                    }.offset(y: 68)
                }
                .frame(width: 250, height: 290)
                .clipped()

                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Listening closely")
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                        Text(message).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2).contentTransition(.opacity)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(LinearGradient(colors: [PitchLabDesign.accent, PitchLabDesign.secondaryAction], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, proxy.size.width * min(1, overallProgress)))
                                    .animation(.easeInOut(duration: 0.4), value: overallProgress)
                            }
                        }.frame(height: 5)
                        HStack {
                            Text(stage == "separation" ? "Separating vocal and accompaniment" : "Song analysis")
                            Spacer()
                            if stage == "separation", let separationProgress {
                                Text("\(Int(separationProgress * 100))%")
                                    .monospacedDigit()
                            }
                        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                            let done = index < stageIndex || stage == "complete"
                            let active = index == stageIndex && stage != "complete"
                            HStack(spacing: 9) {
                                Image(systemName: done ? "checkmark.circle.fill" : (active ? step.symbol : "circle"))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(done ? PitchLabDesign.successAction : (active ? PitchLabDesign.accent : Color.secondary.opacity(0.45)))
                                    .frame(width: 16)
                                Text(step.title).font(.system(size: 12, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active || done ? Color.primary : Color.secondary.opacity(0.72))
                                Spacer()
                                if active { ProgressView().controlSize(.mini).scaleEffect(0.75) }
                            }
                            .animation(.easeInOut(duration: 0.2), value: stage)
                        }
                    }
                }
                .padding(.leading, 28).padding(.trailing, 30)
                .frame(width: 330)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 40, y: 20)
            .frame(width: 630, height: 322)
        }
        .onAppear { animate = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Analyzing song. \(message)")
    }
}

private enum PracticeMode: String, CaseIterable, Identifiable {
    case listen = "Listen"
    case match = "Match"
    case singAlong = "Sing Along"
    var id: String { rawValue }
}

@main
struct PitchLabApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .defaultSize(width: 1180, height: 780)
            .commands {
                CommandGroup(after: .newItem) {
                    Button("Import Song…") { NotificationCenter.default.post(name: .pitchLabImport, object: nil) }
                        .keyboardShortcut("o", modifiers: .command)
                }
            }
    }
}

private extension Notification.Name { static let pitchLabImport = Notification.Name("pitchLabImport") }

private struct LocalPythonRuntime {
    let executableURL: URL
    let environment: [String: String]

    init(root: URL) {
        let venv = root.appendingPathComponent(".venv", isDirectory: true)
        let configURL = venv.appendingPathComponent("pyvenv.cfg")
        let config = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        let fields = Dictionary(uniqueKeysWithValues: config.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return nil }
            return (parts[0], parts[1])
        })
        let version = fields["version"].map { $0.split(separator: ".").prefix(2).joined(separator: ".") } ?? "3.11"
        let sitePackages = venv.appendingPathComponent("lib/python\(version)/site-packages", isDirectory: true)
        let configuredExecutable = fields["executable"].map { URL(fileURLWithPath: $0) }
        if let configuredExecutable, FileManager.default.isExecutableFile(atPath: configuredExecutable.path) {
            executableURL = configuredExecutable
            environment = [
                "HOME": NSHomeDirectory(),
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "TMPDIR": NSTemporaryDirectory(),
                "PYTHONPATH": sitePackages.path,
                "PYTHONNOUSERSITE": "1",
                "PYTHONUNBUFFERED": "1"
            ]
        } else {
            executableURL = venv.appendingPathComponent("bin/python")
            environment = [
                "HOME": NSHomeDirectory(),
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "TMPDIR": NSTemporaryDirectory(),
                "PYTHONNOUSERSITE": "1",
                "PYTHONUNBUFFERED": "1"
            ]
        }
    }
}

struct ContentView: View {
    @State private var selection: Destination = .home
    @State private var analysis: SongAnalysis?
    @State private var lyricsText = ""
    @State private var isMonitoring = false
    @State private var liveContour: [(time: Double, f0: Double)] = []
    @State private var currentTime = 0.0
    @State private var score: ScoreResult?
    @State private var savedSessions: [PracticeSession] = []
    @StateObject private var playback = PracticePlaybackController()
    @State private var practiceMode: PracticeMode = .listen
    @State private var selectedPhraseID = ""
    @State private var practiceSidebarTab: PracticeSidebarTab = .lesson
    @State private var phrasesPerPractice = 1
    @State private var repeatsPhrase = true
    @AppStorage("pitchlab.practice.vocalsEnabled") private var vocalsEnabled = true
    @AppStorage("pitchlab.practice.instrumentalEnabled") private var instrumentalEnabled = true
    @State private var metronomeEnabled = false
    @State private var isPreparingPlayback = false
    @State private var metronomeClock: MetronomeBeatClock?
    @State private var isScrubbing = false
    @State private var profile = UserProfileStore.shared.currentProfile
    @State private var showOnboarding = false
    @State private var showCoach = false
    @State private var importError: String?
    @State private var importErrorTitle = "Couldn’t import audio"
    @State private var isAnalyzing = false
    @State private var analysisStage = "prepare"
    @State private var analysisMessage = "Getting your song ready"
    @State private var separationProgress: Double?
    private let audio = AudioEngineManager()

    var body: some View {
        Group {
            switch selection {
            case .home: homeView
            case .library: libraryView
            case .practice: practiceView
            case .progress: progressView
            case .profile: profileView
            case .settings: AudioSettingsView(
                onInputChange: { try selectAudioInput($0) },
                onOutputChange: { try selectAudioOutput($0) }
            )
            }
        }
        .overlay {
            if isAnalyzing {
                SongAnalysisProgressView(stage: analysisStage, message: analysisMessage, separationProgress: separationProgress)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .zIndex(10)
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .tint(PitchLabDesign.accent)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Workspace", selection: $selection) {
                    ForEach(Destination.allCases) { item in
                        Label(item.rawValue, systemImage: item.symbol).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Choose a PitchLab workspace")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if selection == .practice, analysis != nil {
                    Button(action: playSelectedPractice) {
                        Label(playback.isPlaying ? "Pause" : isPreparingPlayback ? "Preparing…" : "Play", systemImage: playback.isPlaying ? "pause.fill" : isPreparingPlayback ? "hourglass" : "play.fill")
                    }
                    .tint(practiceMode == .singAlong ? PitchLabDesign.successAction : PitchLabDesign.accent)
                    .help("Play the selected phrase")
                    .disabled(isPreparingPlayback)
                }
                Button(action: importSong) { Label("Import", systemImage: "plus") }
                    .help("Import an audio file (⌘O)")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pitchLabImport)) { _ in importSong() }
        .task { refreshSavedSessions() }
        .onChange(of: playback.currentTime) { _, time in
            currentTime = time
            updateMetronome(mediaTime: time)
        }
        .onChange(of: playback.loopCount) { _, _ in
            liveContour.removeAll(); score = nil
            resetMetronomeClock(at: playback.currentMediaTime())
        }
        .onChange(of: playback.isPlaying) { _, playing in
            if playing {
                resetMetronomeClock(at: playback.currentMediaTime())
            } else {
                audio.stopMetronome()
                metronomeClock = nil
                if isMonitoring { stopPitchCapture() }
            }
        }
        .onChange(of: practiceMode) { _, mode in
            guard playback.isPlaying else { return }
            if mode == .listen {
                stopPitchCapture()
            } else if !isMonitoring {
                _ = startPitchCapture()
            }
        }
        .onChange(of: repeatsPhrase) { _, repeats in
            playback.setRepeatsPhrase(repeats)
        }
        .onChange(of: phrasesPerPractice) { _, _ in
            guard !isPreparingPlayback, playback.isPlaying,
                  let first = selectedPracticePhrases.first,
                  let last = selectedPracticePhrases.last else { return }
            playback.play(range: first.start_time...last.end_time, repeats: repeatsPhrase)
        }
        .onChange(of: metronomeEnabled) { _, enabled in
            guard enabled else {
                audio.stopMetronome()
                metronomeClock = nil
                return
            }
            guard playback.isPlaying else { return }
            do {
                try audio.startMetronome()
                resetMetronomeClock(at: playback.currentMediaTime())
            } catch {
                metronomeEnabled = false
                importErrorTitle = "Metronome unavailable"
                importError = "Could not start the metronome: \(error.localizedDescription)"
            }
        }
        .onChange(of: vocalsEnabled) { _, enabled in
            playback.setStemPlayback(vocalsEnabled: enabled, instrumentalEnabled: instrumentalEnabled)
        }
        .onChange(of: instrumentalEnabled) { _, enabled in
            playback.setStemPlayback(vocalsEnabled: vocalsEnabled, instrumentalEnabled: enabled)
        }
        .onChange(of: lyricsText) { _, text in
            guard let hash = analysis?.file_hash else { return }
            UserDefaults.standard.set(text, forKey: "lyrics.\(hash)")
        }
        .onChange(of: selectedPhraseID) { _, id in
            guard !isScrubbing, let phrase = analysis?.phrases.first(where: { $0.id == id }) else { return }
            liveContour.removeAll(); score = nil
            if isPreparingPlayback {
                // The pending load will read the current selection when it is
                // ready; keep its media clock aimed at the newly selected phrase.
                playback.seek(to: phrase.start_time)
            } else if playback.isPlaying,
                      let first = selectedPracticePhrases.first,
                      let last = selectedPracticePhrases.last {
                // AVPlayer updates its loop range in-place and seeks to the new
                // phrase when the current position is outside it.
                playback.play(range: first.start_time...last.end_time, repeats: repeatsPhrase)
            } else {
                playback.seek(to: phrase.start_time)
            }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingWizardView().onDisappear { profile = UserProfileStore.shared.currentProfile }
        }
        .sheet(isPresented: $showCoach) {
            TechniqueCoachView(report: nil) { showCoach = false }
        }
        .alert(importErrorTitle, isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "Please try another audio file.") }
    }

    private var homeView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Learn a song, phrase by phrase.").font(PitchLabDesign.TypeStyle.hero)
                    Text("Listen. Match the melody. Then sing along.").font(.system(size: 16)).foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    Button { importSong() } label: {
                        Label("Choose a song", systemImage: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                    }.buttonStyle(.borderedProminent).controlSize(.large).tint(PitchLabDesign.accent)
                    Button { selection = analysis == nil ? .library : .practice } label: {
                        Label(analysis == nil ? "Explore your library" : "Continue practicing", systemImage: "waveform")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                    }.buttonStyle(.bordered).controlSize(.large).tint(PitchLabDesign.secondaryAction)
                }
                if let analysis {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("READY TO PRACTICE", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent)
                                    .font(PitchLabDesign.TypeStyle.section)
                                Text("\(analysis.notes.count) notes  ·  \(timeLabel(analysis.duration))  ·  \(analysis.phrase_count) phrases")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Open Practice", systemImage: "arrow.up.right") { selection = .practice }
                                .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent)
                        }.padding(18).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    }
                } else {
                    emptyPanel(symbol: "music.note.list", title: "Your practice starts with a song", detail: "Import an audio track to see its vocal melody and practice against the original pitch.")
                }
                HStack(alignment: .top, spacing: 16) {
                    infoCard("Your voice", detail: profile.isCalibrated ? "\(profile.range.voiceClassification.rawValue) · \(profile.range.lowestNote.noteName)–\(profile.range.highestNote.noteName)" : "Calibrate your range for a more personal practice experience.", symbol: "person.crop.circle") {
                        showOnboarding = true
                    }
                    infoCard("Made for focused practice", detail: "See the reference melody and your live pitch together, with clear feedback as you sing.", symbol: "waveform.path") { selection = analysis == nil ? .library : .practice }
                }
            }.padding(32).frame(maxWidth: 900, alignment: .leading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var libraryView: some View {
        VStack(alignment: .leading, spacing: 20) {
            pageHeading("Songs", subtitle: "Your imported practice tracks")
            if let analysis {
                HStack(spacing: 14) {
                    Image(systemName: "waveform").font(.title2).foregroundStyle(.tint).frame(width: 48, height: 48).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent).font(.headline)
                        Text("\(analysis.notes.count) notes · \(timeLabel(analysis.duration)) · \(analysis.phrase_count) phrases").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Practice") { selection = .practice }.buttonStyle(.borderedProminent).tint(PitchLabDesign.successAction)
                }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
                Spacer()
            } else {
                Spacer()
                emptyPanel(symbol: "music.note", title: "No songs yet", detail: "Import a song to analyze its vocal pitch and make it available here.")
                Button("Import Song", systemImage: "plus") { importSong() }
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent).frame(maxWidth: .infinity)
                Spacer()
            }
        }.padding(28)
    }

    private var practiceView: some View {
        VStack(spacing: 0) {
            if let analysis {
                practiceHeader(analysis)
                Divider()
                HStack(spacing: 12) {
                    Picker("Phrase", selection: $selectedPhraseID) {
                        ForEach(Array(analysis.phrases.enumerated()), id: \.element.id) { index, phrase in
                            Text("Phrase \(index + 1) · \(timeLabel(phrase.start_time)) · \(phrase.note_count) notes").tag(phrase.id)
                        }
                    }
                    .frame(maxWidth: 300)
                    Picker("Phrases at a time", selection: $phrasesPerPractice) {
                        ForEach([1, 2, 4], id: \.self) { count in Text("\(count) phrase\(count == 1 ? "" : "s")").tag(count) }
                    }
                    .frame(width: 128)
                    .help("Choose how many consecutive phrases to practice in one take")
                    Picker("Mode", selection: $practiceMode) {
                        ForEach(PracticeMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 370)
                    Toggle("Repeat phrase", isOn: $repeatsPhrase).toggleStyle(.switch).controlSize(.small)
                    Toggle("Metronome", isOn: $metronomeEnabled)
                        .toggleStyle(.switch).controlSize(.small)
                        .disabled(metronomeBPM(analysis) == nil)
                        .help(metronomeBPM(analysis).map { "Click with the song at \(Int($0.rounded())) BPM." } ?? "Tempo is unavailable for this song.")
                    Spacer(minLength: 4)
                    Menu {
                        ForEach([0.65, 0.8, 0.9, 1.0], id: \.self) { rate in
                            Button("\(Int(rate * 100))% speed") { playback.setRate(rate) }
                        }
                    } label: { Label("\(Int(playback.rate * 100))%", systemImage: "speedometer") }
                    .menuStyle(.borderlessButton)
                    Button("Export MIDI…", systemImage: "square.and.arrow.up") { exportVocalMIDI(analysis) }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                HStack(spacing: 18) {
                    Label("Playback tracks", systemImage: "slider.horizontal.3")
                        .font(PitchLabDesign.TypeStyle.caption.weight(.medium)).foregroundStyle(.secondary)
                    Toggle(isOn: Binding(get: { vocalsEnabled }, set: { enabled in
                        vocalsEnabled = enabled
                        playback.setStemPlayback(vocalsEnabled: enabled, instrumentalEnabled: instrumentalEnabled)
                    })) { Label("Vocals", systemImage: "person.wave.2") }
                        .toggleStyle(.switch).controlSize(.small)
                    Toggle(isOn: Binding(get: { instrumentalEnabled }, set: { enabled in
                        instrumentalEnabled = enabled
                        playback.setStemPlayback(vocalsEnabled: vocalsEnabled, instrumentalEnabled: enabled)
                    })) { Label("Instrumental", systemImage: "waveform") }
                        .toggleStyle(.switch).controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.bottom, 7)
                HStack(spacing: 12) {
                    Button(action: playSelectedPractice) {
                        Label(playback.isPlaying ? "Pause" : isPreparingPlayback ? "Preparing…" : practiceMode == .listen ? "Listen to phrase" : "Start practice",
                              systemImage: playback.isPlaying ? "pause.fill" : isPreparingPlayback ? "hourglass" : "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(practiceMode == .singAlong ? PitchLabDesign.successAction : PitchLabDesign.accent)
                    .disabled(isPreparingPlayback)
                    Button {
                        playback.seek(to: selectedPhrase?.start_time ?? 0)
                        liveContour.removeAll(); score = nil
                    } label: { Image(systemName: "backward.end.fill") }
                        .buttonStyle(.bordered).help("Restart phrase")
                    Slider(value: playbackTimeBinding(analysis), in: 0...max(analysis.duration, 0.1)) { editing in
                        isScrubbing = editing
                        if !editing, let phrase = analysis.phrases.first(where: { playback.currentTime >= $0.start_time && playback.currentTime <= $0.end_time }) {
                            selectedPhraseID = phrase.id
                        }
                    }
                        .accessibilityLabel("Song position")
                    Text("\(timeLabel(playback.currentTime)) / \(timeLabel(analysis.duration))")
                        .font(PitchLabDesign.TypeStyle.technical).monospacedDigit().frame(minWidth: 94, alignment: .trailing)
                }
                .padding(.horizontal, 18).padding(.bottom, 8)
                HStack(spacing: 8) {
                    Image(systemName: modeSymbol).foregroundStyle(modeColor)
                    Text(modeDescription).font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary)
                    Spacer()
                    if isMonitoring {
                        if let point = liveContour.last {
                            Label("Mic · \(liveNoteName(point.f0)) · \(Int(point.f0.rounded())) Hz", systemImage: "mic.fill")
                                .font(PitchLabDesign.TypeStyle.caption.weight(.medium)).foregroundStyle(PitchLabDesign.successAction)
                        } else {
                            Label("Mic active · waiting for voice", systemImage: "mic")
                                .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(PitchLabDesign.warmAction)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 9)
                if practiceMode != .listen {
                    HStack(spacing: 8) {
                        Image(systemName: "headphones").foregroundStyle(PitchLabDesign.warmAction)
                        Text("Wear headphones to keep song playback out of your microphone and improve pitch tracking.")
                            .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(PitchLabDesign.warmAction.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    .padding(.horizontal, 18).padding(.bottom, 7)
                }
                HStack(spacing: 0) {
                    PianoRollView(
                        notes: selectedPracticePhrases.flatMap(\.notes),
                        pitchContour: analysis.pitch_contour,
                        techniqueMarkers: analysis.technique_markers ?? [],
                        liveUserContour: liveContour,
                        currentTime: playback.currentTime,
                        visibleDuration: phraseViewportDuration,
                        viewportStart: selectedPracticePhrases.first?.start_time,
                        onSeek: { playback.seek(to: $0) }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    VStack(spacing: 0) {
                        Picker("Practice panel", selection: $practiceSidebarTab) {
                            ForEach(PracticeSidebarTab.allCases) { tab in
                                Label(tab.rawValue, systemImage: tab == .lesson ? "graduationcap" : "text.book.closed").tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(10)
                        Divider()
                        if practiceSidebarTab == .lesson, let phrase = selectedPhrase {
                            PhraseTeacherCard(
                                phrase: phrase,
                                phraseNumber: (analysis.phrases.firstIndex(where: { $0.id == phrase.id }) ?? 0) + 1,
                                markers: (analysis.technique_markers ?? []).filter { $0.start_time < phrase.end_time && $0.end_time >= phrase.start_time }.prefix(4).map { $0 },
                                bpm: metronomeBPM(analysis),
                                onSeek: { playback.seek(to: $0) },
                                onGenerate: { try await generatePhraseLesson(phrase: phrase, analysis: analysis) }
                            )
                            .id(phrase.id)
                            .padding(10)
                            Spacer(minLength: 0)
                        } else if practiceSidebarTab == .lyrics {
                            LyricsAndNotesPanel(
                                songTitle: URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent,
                                artist: "",
                                notes: analysis.notes,
                                techniqueMarkers: analysis.technique_markers ?? [],
                                songDuration: analysis.duration,
                                currentTime: playback.currentTime,
                                lyricsText: $lyricsText,
                                onSeek: { playback.seek(to: $0) },
                                onTranscribeLocally: { try await transcribeLyricsLocally(analysis) },
                                onSyncSuppliedLyrics: { text in try await transcribeLyricsLocally(analysis, suppliedLyrics: text) }
                            )
                        }
                    }
                    .frame(minWidth: 320, idealWidth: 380, maxWidth: 420, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                practiceFeedbackFooter
            } else {
                Spacer()
                emptyPanel(symbol: "waveform", title: "Start with a song", detail: "Choose a track to see its phrases, hear the original, and practice matching the vocal melody.")
                    .frame(maxWidth: 620)
                Button("Choose Audio File…", systemImage: "plus") { importSong() }
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent).padding(.top, 12)
                Spacer()
            }
        }
    }

    private var selectedPhrase: PracticePhrase? {
        guard let analysis else { return nil }
        return analysis.phrases.first(where: { $0.id == selectedPhraseID }) ?? analysis.phrases.first
    }

    private var selectedPracticePhrases: [PracticePhrase] {
        guard let analysis,
              let index = analysis.phrases.firstIndex(where: { $0.id == selectedPhraseID }) ?? analysis.phrases.indices.first else { return [] }
        return Array(analysis.phrases[index..<min(analysis.phrases.count, index + phrasesPerPractice)])
    }

    private var phraseViewportDuration: Double {
        guard let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last else { return 8 }
        return max(4, last.end_time - first.start_time + 0.8)
    }

    private var modeSymbol: String {
        switch practiceMode {
        case .listen: "headphones"
        case .match: "ear.and.waveform"
        case .singAlong: "mic"
        }
    }

    private var modeColor: Color {
        practiceMode == .singAlong ? PitchLabDesign.successAction : PitchLabDesign.accent
    }

    private var modeDescription: String {
        switch practiceMode {
        case .listen: "Listen to the selected tracks and follow the target notes."
        case .match: "Sing with your selected reference tracks; your microphone pitch appears on the timeline."
        case .singAlong: "Sing with your selected tracks while your live pitch follows the timeline."
        }
    }

    private func liveNoteName(_ frequency: Double) -> String {
        guard frequency.isFinite, frequency > 0 else { return "—" }
        let midi = Int((69 + 12 * log2(frequency / 440)).rounded())
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[(midi % 12 + 12) % 12])\(midi / 12 - 1)"
    }

    private func practiceHeader(_ analysis: SongAnalysis) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent)
                    .font(PitchLabDesign.TypeStyle.section).lineLimit(1)
                Text("\(analysis.phrases.count) phrases · \(analysis.notes.count) detected notes · \(timeLabel(analysis.duration))")
                    .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
            }
            Label(analysis.estimated_key.map { "\($0) scale" } ?? "Scale unavailable", systemImage: "music.note")
                .font(PitchLabDesign.TypeStyle.detail.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                .background(.quaternary.opacity(0.55), in: Capsule())
            Label(tempoLabel(analysis), systemImage: "metronome")
                .font(PitchLabDesign.TypeStyle.detail.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                .background(.quaternary.opacity(0.55), in: Capsule())
                .help("Tempo detection can report half-time or double-time. Lower and higher pulse estimates are shown.")
            Spacer()
            if isMonitoring {
                Label("Pitch tracking", systemImage: "waveform")
                    .font(PitchLabDesign.TypeStyle.detail.weight(.medium)).foregroundStyle(PitchLabDesign.successAction)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var practiceFeedbackFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if let score {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Pitch \(Int(score.pitchAccuracy))%  ·  Onset \(Int(score.timingAccuracy))%  ·  Coverage \(Int(score.durationAccuracy))%")
                            .font(PitchLabDesign.TypeStyle.detail.weight(.semibold))
                        Text(score.feedback).font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                    }
                } else if playback.isPlaying && !liveContour.isEmpty {
                    Text("Listening to your attempt… Evaluation is ready when the phrase ends.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(liveContour.isEmpty ? "Choose Listen to hear the phrase, Match to practice the vocal guide, or Sing Along with the full track." : "Take captured. Evaluate this phrase for note-by-note feedback.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button { liveContour.removeAll(); score = nil } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("Clear this attempt").disabled(liveContour.isEmpty)
                Button(playback.isPlaying ? "Recording…" : "Evaluate Phrase", systemImage: playback.isPlaying ? "waveform" : "checkmark", action: evaluate)
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.successAction).disabled(liveContour.isEmpty || playback.isPlaying)
            }
            if let score {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(score.noteResults) { note in
                            noteFeedbackChip(note)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 11)
    }

    private func noteFeedbackChip(_ note: NotePracticeResult) -> some View {
        let hasPitch = note.voicedFrameCount > 0
        let color = hasPitch ? (note.pitchAccuracy >= 99 ? PitchLabDesign.successAction : PitchLabDesign.warmAction) : Color.secondary
        let result = hasPitch ? "\(note.averageSignedCents >= 0 ? "+" : "")\(Int(note.averageSignedCents.rounded()))¢" : "Not heard"
        return VStack(alignment: .leading, spacing: 2) {
            Text(note.noteName).font(PitchLabDesign.TypeStyle.caption.weight(.semibold))
            Text(result).font(PitchLabDesign.TypeStyle.technical).foregroundStyle(color)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func playbackTimeBinding(_ analysis: SongAnalysis) -> Binding<Double> {
        Binding(
            get: { playback.currentTime },
            set: { value in
                playback.seek(to: value)
                if isScrubbing,
                   let phrase = analysis.phrases.first(where: { value >= $0.start_time && value <= $0.end_time }) {
                    selectedPhraseID = phrase.id
                }
            }
        )
    }

    private func playSelectedPractice() {
        guard let analysis else { return }
        if playback.isPlaying {
            playback.pause(); stopPitchCapture(); return
        }
        guard !isPreparingPlayback else { return }
        guard let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last else { return }
        // Starting another take after a completed score must not mix old and new samples.
        // Keep the contour when resuming a paused take mid-phrase.
        if score != nil {
            playback.seek(to: first.start_time)
            liveContour.removeAll(); score = nil
        } else if playback.currentTime < first.start_time || playback.currentTime >= last.end_time {
            liveContour.removeAll(); score = nil
        }
        guard vocalsEnabled || instrumentalEnabled else {
            importErrorTitle = "No playback tracks enabled"
            importError = "Turn on Vocals or Instrumental to hear the selected phrase."
            return
        }
        isPreparingPlayback = true
        Task { @MainActor in
            defer { isPreparingPlayback = false }
            do {
                try await playback.load(
                    vocalURL: URL(fileURLWithPath: analysis.vocal_stem),
                    instrumentalURL: URL(fileURLWithPath: analysis.instrumental_stem),
                    vocalsEnabled: vocalsEnabled,
                    instrumentalEnabled: instrumentalEnabled
                )
            } catch {
                importErrorTitle = "Could not prepare song tracks"
                importError = error.localizedDescription
                return
            }
            guard let first = selectedPracticePhrases.first,
                  let last = selectedPracticePhrases.last else { return }
            playback.setStemPlayback(vocalsEnabled: vocalsEnabled, instrumentalEnabled: instrumentalEnabled)
            if practiceMode == .listen {
                stopPitchCapture()
            } else if !isMonitoring, !startPitchCapture() {
                return
            }
            if metronomeEnabled {
                do { try audio.startMetronome() }
                catch {
                    metronomeEnabled = false
                    importErrorTitle = "Metronome unavailable"
                    importError = "Could not start the metronome: \(error.localizedDescription)"
                    return
                }
            }
            playback.play(range: first.start_time...last.end_time, repeats: repeatsPhrase)
        }
    }

    private func metronomeBPM(_ analysis: SongAnalysis) -> Double? {
        [analysis.estimated_bpm, analysis.alternate_bpm]
            .compactMap { $0 }
            .filter { $0.isFinite && $0 > 0 }
            .min()
    }

    private func resetMetronomeClock(at mediaTime: Double) {
        guard metronomeEnabled, let analysis, let bpm = metronomeBPM(analysis) else {
            metronomeClock = nil
            return
        }
        metronomeClock = MetronomeBeatClock(bpm: bpm, beatOffset: analysis.beat_offset_seconds ?? 0, startingAt: mediaTime)
    }

    private func updateMetronome(mediaTime: Double) {
        guard metronomeEnabled, playback.isPlaying, let analysis, let bpm = metronomeBPM(analysis) else { return }
        if metronomeClock?.bpm != bpm {
            metronomeClock = MetronomeBeatClock(bpm: bpm, beatOffset: analysis.beat_offset_seconds ?? 0, startingAt: mediaTime)
        }
        guard var clock = metronomeClock else { return }
        while let tick = clock.nextTick(mediaTime: mediaTime, playbackRate: playback.rate) {
            let hostTime = AVAudioTime.hostTime(forSeconds: ProcessInfo.processInfo.systemUptime + tick.delay)
            audio.scheduleMetronomeClick(atHostTime: hostTime, accented: tick.beatIndex.isMultiple(of: 4))
            if tick.delay > 0 { break }
        }
        metronomeClock = clock
    }

    private func startPitchCapture() -> Bool {
        audio.onLivePitchSampleDetected = { f0, confidence, sampleHostTime in
            guard f0 > 0, confidence >= 0.3 else { return }
            DispatchQueue.main.async {
                guard self.isMonitoring || self.practiceMode != .listen else { return }
                let captureAge = max(0, ProcessInfo.processInfo.systemUptime - sampleHostTime)
                let alignedTime = max(0, self.playback.currentMediaTime() - captureAge * self.playback.rate)
                // Keep enough leading/trailing audio for the scorer's ±1 s
                // phrase alignment search. A tight gate here discarded delayed
                // starts before the scorer could align them.
                if self.selectedPracticePhrases.contains(where: { alignedTime >= $0.start_time - 1.05 && alignedTime <= $0.end_time + 1.05 }) {
                    self.liveContour.append((time: alignedTime, f0: Double(f0)))
                }
            }
        }
        do {
            try audio.startLiveInputMonitoring()
            isMonitoring = true
            return true
        } catch {
            importErrorTitle = "Microphone unavailable"
            importError = error.localizedDescription
            return false
        }
    }

    private func selectAudioInput(_ uniqueID: String?) throws {
        stopPitchCapture()
        try audio.selectInputDevice(uniqueID: uniqueID)
    }

    private func selectAudioOutput(_ uniqueID: String?) throws {
        try audio.selectMetronomeOutputDevice(uniqueID: uniqueID)
        playback.setOutputDevice(uniqueID: uniqueID)
    }

    private func stopPitchCapture() {
        guard isMonitoring else { return }
        audio.stop()
        isMonitoring = false
    }

    private var progressView: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            pageHeading("Progress", subtitle: "Review saved phrase scores and pitch feedback.")
            if let score {
                HStack(spacing: 12) {
                    metric("Overall", value: "\(Int(score.overallScore))%")
                    metric("Pitch accuracy", value: "\(Int(score.pitchAccuracy))%")
                    metric("Mean deviation", value: "\(String(format: "%.1f", score.averageCentsError))¢")
                }
                Text(score.feedback).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } else if savedSessions.isEmpty {
                emptyPanel(symbol: "chart.xyaxis.line", title: "Progress appears as you practice", detail: "Complete a take in Practice to see its pitch accuracy and deviation here.")
                Button("Go to Practice", systemImage: "waveform") { selection = analysis == nil ? .library : .practice }
                    .buttonStyle(.bordered).tint(PitchLabDesign.secondaryAction)
            }
            if !savedSessions.isEmpty {
                Text("Recent practice").font(PitchLabDesign.TypeStyle.section).padding(.top, 6)
                ForEach(savedSessions.prefix(30)) { session in
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").foregroundStyle(PitchLabDesign.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.songName).font(PitchLabDesign.TypeStyle.detail.weight(.semibold))
                            Text("\(session.phraseName) · \(session.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(session.result.pitchAccuracy))%")
                            .font(PitchLabDesign.TypeStyle.metric.monospacedDigit()).foregroundStyle(PitchLabDesign.successAction)
                        Text("\(String(format: "%.1f", session.result.averageCentsError))¢")
                            .font(PitchLabDesign.TypeStyle.technical).foregroundStyle(.secondary)
                    }
                    .padding(12).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 11))
                }
            }
        }.padding(28).frame(maxWidth: 900, alignment: .leading)
        }
    }

    private var profileView: some View {
        VStack(alignment: .leading, spacing: 20) {
            pageHeading("Vocal Profile", subtitle: "Your range and voice calibration")
            if profile.isCalibrated {
                HStack(spacing: 12) {
                    metric("Voice type", value: profile.range.voiceClassification.rawValue)
                    metric("Vocal range", value: "\(profile.range.lowestNote.noteName)–\(profile.range.highestNote.noteName)")
                    metric("Span", value: "\(profile.range.totalSemitones) semitones")
                }
                Button("Recalibrate Voice", systemImage: "slider.horizontal.3") { showOnboarding = true }
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent)
                Spacer()
            } else {
                Spacer()
                emptyPanel(symbol: "person.crop.circle", title: "Get to know your voice", detail: "A short calibration helps PitchLab tailor practice to your comfortable range.")
                Button("Calibrate Voice", systemImage: "mic") { showOnboarding = true }
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent)
                Spacer()
            }
        }.padding(28)
    }

    private func evaluate() {
        let targetNotes = selectedPracticePhrases.flatMap(\.notes)
        guard !targetNotes.isEmpty else { return }
        let result = PitchScorer.evaluateAttempt(userContour: liveContour, targetNotes: targetNotes, tolerance: .intermediate)
        score = result
        guard let analysis, let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last else { return }
        let songName = URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent
        do {
            let firstNumber = (analysis.phrases.firstIndex(where: { $0.id == first.id }) ?? 0) + 1
            let lastNumber = (analysis.phrases.firstIndex(where: { $0.id == last.id }) ?? 0) + 1
            let label = firstNumber == lastNumber ? "Phrase \(firstNumber)" : "Phrases \(firstNumber)–\(lastNumber)"
            let saved = try PracticeSessionStore.shared.save(songName: songName, fileHash: analysis.file_hash, phraseName: label, result: result)
            savedSessions.insert(saved, at: 0)
        } catch { importError = "Your score was calculated but could not be saved: \(error.localizedDescription)" }
    }

    private func refreshSavedSessions() {
        savedSessions = (try? PracticeSessionStore.shared.recentSessions()) ?? []
    }

    private func exportVocalMIDI(_ analysis: SongAnalysis) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.midi]
        panel.nameFieldStringValue = URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent + " Vocal Melody.mid"
        panel.title = "Export Vocal Melody as MIDI"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let midi = MIDIExporter.makeMIDI(notes: analysis.notes, tempoBPM: min(analysis.estimated_bpm ?? 120, analysis.alternate_bpm ?? 120),
                                         key: analysis.estimated_key,
                                         title: URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent)
        do { try midi.write(to: url, options: .atomic) }
        catch { importError = "Could not save MIDI: \(error.localizedDescription)" }
    }

    private func transcribeLyricsLocally(_ analysis: SongAnalysis, suppliedLyrics: String? = nil) async throws -> String {
        let sourceFile = URL(fileURLWithPath: #filePath)
        let root = sourceFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let pythonRuntime = LocalPythonRuntime(root: root)
        let script = root.appendingPathComponent("analysis-engine/transcribe_lyrics.py").path
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pitchlab-lyrics-\(UUID().uuidString).lrc")
        let lyricsInputURL = suppliedLyrics.map { _ in
            FileManager.default.temporaryDirectory.appendingPathComponent("pitchlab-lyrics-\(UUID().uuidString).txt")
        }
        if let suppliedLyrics, let lyricsInputURL {
            try suppliedLyrics.write(to: lyricsInputURL, atomically: true, encoding: .utf8)
        }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = pythonRuntime.executableURL
            process.environment = pythonRuntime.environment
            process.currentDirectoryURL = root
            process.arguments = [script, "--audio", analysis.vocal_stem, "--output", outputURL.path]
            if let lyricsInputURL {
                process.arguments?.append(contentsOf: ["--lyrics-input", lyricsInputURL.path])
            }
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            do {
                try process.run()
                process.waitUntilExit()
                let output = stdout.fileHandleForReading.readDataToEndOfFile()
                let errors = stderr.fileHandleForReading.readDataToEndOfFile()
                guard process.terminationStatus == 0,
                      let lyrics = try? String(contentsOf: outputURL, encoding: .utf8),
                      !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    let message = String(data: errors.isEmpty ? output : errors, encoding: .utf8) ?? ""
                    throw NSError(domain: "PitchLabLyrics", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? "Local transcription did not produce timed lyrics." : message])
                }
                try? FileManager.default.removeItem(at: outputURL)
                if let lyricsInputURL { try? FileManager.default.removeItem(at: lyricsInputURL) }
                return lyrics
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                if let lyricsInputURL { try? FileManager.default.removeItem(at: lyricsInputURL) }
                throw error
            }
        }.value
    }

    private func generatePhraseLesson(phrase: PracticePhrase, analysis: SongAnalysis) async throws -> PhraseTeacherLesson {
        let sourceFile = URL(fileURLWithPath: #filePath)
        let root = sourceFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let markers = (analysis.technique_markers ?? []).filter { $0.start_time < phrase.end_time && $0.end_time >= phrase.start_time }
        let evidence: [String: Any] = [
            "phrase_number": (analysis.phrases.firstIndex(where: { $0.id == phrase.id }) ?? 0) + 1,
            "duration_seconds": phrase.duration,
            "tempo_bpm": metronomeBPM(analysis) as Any? ?? NSNull(),
            "notes": phrase.notes.map { note in
                ["name": note.note_name, "start_seconds": max(0, note.start_time - phrase.start_time),
                 "duration_seconds": note.duration, "confidence": note.average_confidence]
            },
            "vocal_markers": markers.map { marker in
                ["kind": marker.kind, "label": marker.label,
                 "start_seconds": max(0, marker.start_time - phrase.start_time),
                 "duration_seconds": max(0, marker.end_time - marker.start_time), "detail": marker.detail]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys])
        let pythonRuntime = LocalPythonRuntime(root: root)
        let script = root.appendingPathComponent("analysis-engine/phrase_teacher.py")
        return try await PhraseTeacherService.generate(evidence: data, python: pythonRuntime.executableURL, environment: pythonRuntime.environment, script: script)
    }

    private func tempoLabel(_ analysis: SongAnalysis) -> String {
        guard let bpm = analysis.estimated_bpm, bpm > 0 else { return "Tempo unavailable" }
        if let alternate = analysis.alternate_bpm, alternate > 0 {
            return "\(Int(min(bpm, alternate).rounded())) / \(Int(max(bpm, alternate).rounded())) BPM"
        }
        return "\(Int(bpm.rounded())) BPM"
    }

    private func importSong() {
        importErrorTitle = "Couldn’t import audio"
        let panel = NSOpenPanel()
        panel.title = "Choose audio for practice"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        analysisStage = "prepare"
        analysisMessage = "Opening audio and checking its format"
        separationProgress = nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { isAnalyzing = true }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let pythonRuntime = LocalPythonRuntime(root: root)
        let cli = root.appendingPathComponent("analysis-engine/cli.py").path
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pitchlab-\(UUID().uuidString)").path
        Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = pythonRuntime.executableURL
            process.currentDirectoryURL = root
            process.environment = pythonRuntime.environment
            process.arguments = [cli, "--audio", url.path, "--outdir", output, "--mode", "demucs_local"]
            let errors = Pipe()
            process.standardError = errors
            errors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                for line in text.split(whereSeparator: \.isNewline) {
                    let prefix = "PITCHLAB_PROGRESS|"
                    guard line.hasPrefix(prefix),
                          let eventData = String(line.dropFirst(prefix.count)).data(using: .utf8),
                          let event = try? JSONDecoder().decode(AnalysisProgressEvent.self, from: eventData) else { continue }
                    Task { @MainActor in
                        analysisStage = event.stage
                        analysisMessage = event.message
                        separationProgress = event.stage == "separation" ? event.percent.map { Double($0) / 100 } : nil
                    }
                }
            }
            do {
                try process.run()
                errors.fileHandleForWriting.closeFile()
                process.waitUntilExit()
                errors.fileHandleForReading.readabilityHandler = nil
                let errorText = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let json = URL(fileURLWithPath: output).appendingPathComponent("analysis.json")
                guard process.terminationStatus == 0,
                      let data = try? Data(contentsOf: json),
                      let result = try? JSONDecoder().decode(SongAnalysis.self, from: data) else {
                    throw NSError(domain: "PitchLabImport", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errorText.isEmpty ? "Audio analysis did not produce a result." : errorText])
                }
                await MainActor.run {
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) { isAnalyzing = false }
                    stopPitchCapture()
                    playback.stop()
                    analysis = result
                    lyricsText = UserDefaults.standard.string(forKey: "lyrics.\(result.file_hash)") ?? ""
                    selectedPhraseID = result.phrases.first?.id ?? ""
                    playback.load(url: URL(fileURLWithPath: result.original_mix_path ?? result.audio_path))
                    if let firstPhrase = result.phrases.first { playback.seek(to: firstPhrase.start_time) }
                    selection = .practice
                    score = nil
                    liveContour.removeAll()
                }
            } catch { await MainActor.run { isAnalyzing = false; importError = error.localizedDescription } }
        }
    }

    private func pageHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(title).font(PitchLabDesign.TypeStyle.page); Text(subtitle).font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func emptyPanel(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(PitchLabDesign.TypeStyle.section)
            Text(detail).font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }.frame(maxWidth: .infinity).padding(28).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
    }
    private func infoCard(_ title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: symbol).font(PitchLabDesign.TypeStyle.section)
                Text(detail).font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                HStack { Text("Learn more").font(.caption.weight(.medium)); Image(systemName: "arrow.right").font(.caption) }.foregroundStyle(.tint)
            }.frame(maxWidth: .infinity, minHeight: 90, alignment: .leading).padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary); Text(value).font(PitchLabDesign.TypeStyle.metric).lineLimit(1).minimumScaleFactor(0.75) }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading).padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }
    private func timeLabel(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}
