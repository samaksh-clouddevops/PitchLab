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
    case today = "Today"
    case mastery = "Mastery"
    case lyrics = "Lyrics"
    var id: String { rawValue }
}

private struct MicrophoneTimingSettings: View {
    @AppStorage private var delay: Int

    init(key: String) {
        _delay = AppStorage(wrappedValue: 0, key)
    }

    var body: some View {
        Section("Microphone timing") {
            Stepper("Device delay: \(delay) ms", value: $delay, in: PracticeCaptureTiming.limits, step: 5)
            Text("If your pitch trace consistently appears late, increase the delay. If early, decrease it. Saved for this microphone and playback device.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Reset to 0 ms") { delay = 0 }.disabled(delay == 0)
        }
    }
}

private struct AudioSettingsView: View {
    let onInputChange: (String?) throws -> Void
    let onOutputChange: (String?) throws -> Void
    @AppStorage("pitchlab.audioInputUID") private var inputUID = ""
    @AppStorage("pitchlab.audioOutputUID") private var outputUID = ""
    @AppStorage(LocalPythonRuntime.environmentKey) private var environmentFolder = ""
    @AppStorage("pitchlab.inputChannel") private var inputChannel = 0
    @AppStorage("pitchlab.skillTier") private var skillTier = ""
    @AppStorage("pitchlab.matchOctaves") private var matchOctaves = false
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
                Stepper(inputChannel == 0 ? "Channel: Automatic" : "Channel: \(inputChannel)", value: $inputChannel, in: 0...128)
                Text("Automatic uses the strongest input. Choose a channel for a multi-input interface.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Practice performance") {
                PerformanceSettings()
                Text("Maximum follows the display. Balanced requests 60 updates/s and Battery Saver 30, without changing audio or scoring.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Scoring") {
                Picker("Pitch tolerance", selection: $skillTier) {
                    Text("Use vocal profile").tag("")
                    ForEach(SkillLevel.allCases, id: \.rawValue) { level in
                        let name = String(describing: level).capitalized
                        Text("\(name) (±\(Int(level.rawValue))¢)").tag(name)
                    }
                }
                Toggle("Accept matching notes in other octaves", isOn: $matchOctaves)
            }
            Section("Audio output") {
                Picker("Playback device", selection: $outputUID) {
                    Text("System default").tag("")
                    ForEach(outputDevices) { device in Text(device.name).tag(device.id) }
                }
                Text("Used for song playback and synced metronome clicks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let key = AudioDeviceManager.timingKey(input: inputUID, output: outputUID)
            MicrophoneTimingSettings(key: key).id(key)
            Section("Analysis engine") {
                Text(environmentFolder.isEmpty ? "Automatic: PitchLab project or Application Support" : environmentFolder)
                    .font(.caption).textSelection(.enabled)
                HStack {
                    Button("Choose Python environment…") { chooseEnvironment() }
                    if !environmentFolder.isEmpty {
                        Button("Use automatic discovery") { environmentFolder = ""; errorMessage = nil }
                    }
                }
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

    private func chooseEnvironment() {
        let panel = NSOpenPanel()
        panel.title = "Select your PitchLab project folder or Python 3.11 virtual environment"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard let python = LocalPythonRuntime.interpreter(in: folder) else {
            errorMessage = "No working Python executable found. Select a folder containing .venv or the virtual environment itself."
            return
        }
        environmentFolder = python.deletingLastPathComponent().deletingLastPathComponent().path
        errorMessage = nil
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

struct ContentView: View {
    @State private var selection: Destination = .home
    @State private var analysis: SongAnalysis?
    @State private var originalSong: SongAnalysis?
    @State private var keyRender: PracticeKeyRender?
    @State private var keyPreview: PracticeKeyRender?
    @State private var previewTicket: UUID?
    @State private var showKeyPicker = false
    @State private var preparingKey = false
    @State private var keySteps = 0
    @State private var goalSteps = 0
    @State private var keyProgress = KeyProgress()
    @State private var comparison: GuidedComparison?
    @State private var exercise: CorrectiveExercise?
    @State private var retest: CorrectiveExercise?
    private var controlledPractice: Bool { comparison != nil || retest != nil }
    @State private var mixedSpeed = false
    @State private var skippedStart = false
    @State private var practicePass = PracticePass()
    @State private var feedbackSession: PracticeSession?
    @State private var rangeRevision = UUID()
    @State private var songDifficulty: SongDifficulty?
    @State private var songs: [SongLibrary.Entry] = []
    @State private var activeSongID: UUID?
    @State private var headphonesConfirmed = false
    @AppStorage("pitchlab.inputChannel") private var inputChannel = 0
    @AppStorage("pitchlab.skillTier") private var skillTier = ""
    @AppStorage("pitchlab.matchOctaves") private var matchOctaves = false
    @State private var lyricsText = ""
    @State private var isMonitoring = false
    // Sample arrival must not invalidate the whole workspace. The roll samples the
    // display buffer; transport ticks refresh the textual guidance and take controls.
    private final class LiveTake {
        var samples: [(time: Double, f0: Double)] = []
        var trace = PianoRollTrace()
        var guidance = LivePitchGuidance()
        // A seek, selection change or new pass replaces LiveTake. Resolve the
        // targets once, rather than rebuilding a phrase array at every hop.
        var targets: [PracticePhrase]?
        var rolling = false
    }
    @State private var liveTake = LiveTake()
    private var liveContour: [(time: Double, f0: Double)] { liveTake.samples }
    @State private var analysisRevision = UUID()
    @State private var feedback = PracticeFeedback()
    @State private var moreHistory = false
    private var score: ScoreResult? { feedback.score }
    private var practiceLevel: SkillLevel {
        SkillLevel(profileTier: skillTier.isEmpty ? profile.pitchPrecision.initialSkillTier : skillTier)
    }
    @State private var savedSessions: [PracticeSession] = []
    @StateObject private var playback = PracticePlaybackController()
    @State private var practiceMode: PracticeMode = .listen
    @State private var selectedPhraseID = ""
    @State private var practiceSidebarTab: PracticeSidebarTab = .lesson
    @AppStorage("pitchlab.practiceInspector") private var showInspector = true
    @AppStorage("pitchlab.practiceMixer") private var showMixer = false
    @State private var focusWindow: NSWindow?
    @State private var enteredFullScreen = false
    private var focusing: Bool { focusWindow != nil }
    private static let wholeSong = 0
    @State private var phrasesPerPractice = 1
    @State private var repeatsPhrase = false
    @State private var customLoop: GuidedLoop?
    @State private var waveTools = WaveformTools()
    @State private var showLoopTools = false
    @State private var counting: Int?
    @AppStorage(PracticePerformance.preference) private var performance = PracticePerformance.maximum
    @AppStorage("pitchlab.practice.diagnostics") private var showDiagnostics = false
    @State private var diagnostics = PracticeDiagnostics()
    @AppStorage("pitchlab.practice.vocalsEnabled") private var vocalsEnabled = true
    @AppStorage("pitchlab.practice.instrumentalEnabled") private var instrumentalEnabled = true
    @State private var metronomeEnabled = false
    @State private var isPreparingPlayback = false
    @State private var metronomeClock: MetronomeBeatClock?
    @State private var isScrubbing = false
    @State private var profile = UserProfileStore.shared.currentProfile
    @State private var showOnboarding = false
    @State private var showCoach = false
    @State private var showPerformance = false
    @State private var importError: String?
    @State private var importErrorTitle = "Couldn’t import audio"
    @State private var isAnalyzing = false
    @State private var analysisStage = "prepare"
    @State private var analysisMessage = "Getting your song ready"
    @State private var separationProgress: Double?
    @State private var audio = AudioEngineManager()
    @State private var captureID = UUID()

    private var guideEnabled: Bool { vocalsEnabled && (practiceMode == .listen || headphonesConfirmed) }

    private func applyTracks() {
        if playback.isPlaying { practicePass.observeGuide(guideEnabled) }
        playback.setStemPlayback(vocalsEnabled: guideEnabled, instrumentalEnabled: instrumentalEnabled)
    }

    var body: some View { presentedWorkspace }

    private var workspaceContent: some View {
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
            } else if preparingKey {
                ProgressView("Preparing practice key on this Mac…")
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .tint(PitchLabDesign.accent)
        .toolbar {
            if !focusing {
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
                    Button(action: importSong) { Label("Import", systemImage: "plus") }
                        .help("Import an audio file (⌘O)")
                }
            }
        }
    }

    private var workspaceLifecycle: some View {
        workspaceContent
        .task(id: performance) { await VocalPreview.apply(performance) }
        .onChange(of: showDiagnostics) { _, _ in diagnostics.reset() }
        .onReceive(NotificationCenter.default.publisher(for: .pitchLabImport)) { _ in importSong() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { event in
            if let window = event.object as? NSWindow, window === focusWindow {
                focusWindow = nil
                enteredFullScreen = false
            }
        }
        .task {
            refreshSavedSessions()
            refreshSongs()
            do {
                try selectAudioInput(UserDefaults.standard.string(forKey: "pitchlab.audioInputUID"))
                try selectAudioOutput(UserDefaults.standard.string(forKey: "pitchlab.audioOutputUID"))
            } catch { importErrorTitle = "Audio settings"; importError = error.localizedDescription }
        }
        .onChange(of: selection) { _, workspace in
            if workspace != .practice {
                cancelCountIn()
                leaveFocus()
                exercise = nil
                endComparison()
                showKeyPicker = false
                playback.pause(); stopPitchCapture(); headphonesConfirmed = false
            }
            if workspace == .library || workspace == .home { refreshSongs() }
            if workspace == .progress { refreshSavedSessions() }
        }
        .onChange(of: playback.currentTime) { _, time in
            updateMetronome(mediaTime: time)
        }
        .onChange(of: playback.completedPasses) { _, _ in
            // Snapshot each voiced take before a loop clears its live contour.
            if practiceMode != .listen {
                if liveContour.isEmpty {
                    feedback.markSilent()
                    feedbackSession = nil
                    if comparison == nil && customLoop == nil { keyProgress = KeyProgress() }
                }
                else { evaluate(repeating: playback.isPlaying, completed: !skippedStart) }
            }
            mixedSpeed = false
            skippedStart = false
            practicePass = PracticePass(automaticLoop: playback.isPlaying, guideEnabled: playback.isPlaying && guideEnabled)
            if playback.isPlaying {
                liveTake = LiveTake()
                resetMetronomeClock(at: playback.currentMediaTime())
            }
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
    }

    private var practiceLifecycle: some View {
        workspaceLifecycle
        .onChange(of: practiceMode) { _, mode in
            endComparison()
            playback.pause()
            stopPitchCapture()
            clearTake()
            if let first = selectedPracticePhrases.first { playback.seek(to: first.start_time) }
            headphonesConfirmed = false
            applyTracks()
        }
        .onChange(of: repeatsPhrase) { _, repeats in
            playback.setRepeatsPhrase(repeats)
        }
        .onChange(of: phrasesPerPractice) { _, _ in
            exitLoop()
            endComparison()
            clearTake()
            guard let first = selectedPracticePhrases.first,
                  let last = selectedPracticePhrases.last else { return }
            if playback.isPlaying {
                playback.play(range: first.start_time...last.end_time, repeats: repeatsPhrase, from: first.start_time)
            } else { playback.seek(to: first.start_time) }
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
        .onChange(of: guideEnabled) { _, _ in applyTracks() }
        .onChange(of: instrumentalEnabled) { _, _ in applyTracks() }
        .onChange(of: practiceLevel) { _, _ in endComparison() }
        .onChange(of: matchOctaves) { _, _ in endComparison() }
        .onChange(of: lyricsText) { _, text in
            guard let hash = analysis?.file_hash else { return }
            UserDefaults.standard.set(text, forKey: "lyrics.\(hash)")
        }
    }

    private var presentedWorkspace: some View {
        practiceLifecycle
        .sheet(isPresented: $showOnboarding) {
            OnboardingWizardView().onDisappear { profile = UserProfileStore.shared.currentProfile }
        }
        .sheet(isPresented: $showCoach) {
            TechniqueCoachView(report: nil) { showCoach = false }
        }
        .sheet(item: $exercise) { plan in
            ExerciseSheet(exercise: plan, retest: prepareRetest)
        }
        .sheet(isPresented: $showPerformance, onDismiss: {
            refreshSavedSessions()
            rangeRevision = UUID()
        }) {
            if let analysis, let activeSongID {
                PerformanceSheet(song: analysis, songID: activeSongID, steps: keySteps, level: practiceLevel) { phrase in
                    practiceMode = .match
                    revealLesson()
                    repeatsPhrase = false
                    phrasesPerPractice = 1
                    selectPhrase(phrase.id)
                }
            }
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
                    Button {
                        if analysis != nil { selection = .practice }
                        else if let recent = songs.first { openSong(recent.id) }
                        else { selection = .library }
                    } label: {
                        Label(songs.isEmpty && analysis == nil ? "Explore your library" : "Continue practicing", systemImage: "waveform")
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
                } else if let recent = songs.first {
                    Label("\(recent.title) · Resume phrase \(recent.lastPhrase ?? 1) of \(recent.phrases)", systemImage: "bookmark")
                } else {
                    emptyPanel(symbol: "music.note.list", title: "Your practice starts with a song", detail: "Import an audio track to see its vocal melody and practice against the original pitch.")
                }
                if let last = savedSessions.first {
                    Button("Practice history · \(last.songName) · \(last.phraseName) · \(Int(last.result.overallScore))%") { selection = .progress }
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
            if !songs.isEmpty {
                List(songs) { song in
                    HStack(spacing: 14) {
                        Image(systemName: "waveform").foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title).font(.headline)
                            Text("\(song.notes) notes · \(timeLabel(song.duration)) · \(song.phrases) phrases").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Resume phrase \(song.lastPhrase ?? 1)") { openSong(song.id) }.disabled(isAnalyzing || isPreparingPlayback)
                    }
                }
            } else {
                Spacer()
                emptyPanel(symbol: "music.note", title: "No songs yet", detail: "Import a song to analyze its vocal pitch and make it available here.")
                Button("Import Song", systemImage: "plus") { importSong() }
                    .buttonStyle(.borderedProminent).tint(PitchLabDesign.accent).frame(maxWidth: .infinity)
                Spacer()
            }
        }.padding(28)
    }

    private func leaveFocus() {
        if let window = focusWindow, enteredFullScreen, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        focusWindow = nil
        enteredFullScreen = false
    }

    private func revealLesson() {
        leaveFocus()
        showInspector = true
        practiceSidebarTab = .lesson
    }

    private var focusButton: some View {
        Button(focusing ? "Exit Focus" : "Focus", systemImage: focusing ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
            if focusing { leaveFocus() }
            else if let window = NSApp.keyWindow {
                focusWindow = window
                enteredFullScreen = !window.styleMask.contains(.fullScreen)
                if enteredFullScreen { window.toggleFullScreen(nil) }
            }
        }
        .keyboardShortcut("f", modifiers: [.command, .shift])
        .help("Toggle full-screen practice (⇧⌘F)")
    }

    private func practiceNavigation(_ analysis: SongAnalysis) -> some View {
        HStack(spacing: 8) {
            phraseStep(-1, in: analysis)
            Picker("Phrase", selection: Binding(get: { selectedPhraseID }, set: { selectPhrase($0) })) {
                ForEach(analysis.phrases.indices, id: \.self) { index in
                    let phrase = analysis.phrases[index]
                    Text("Phrase \(index + 1) · \(timeLabel(phrase.start_time)) · \(phrase.note_count) notes").tag(phrase.id)
                }
            }
            .labelsHidden().frame(minWidth: 100, maxWidth: 240)
            phraseStep(1, in: analysis)
            Picker("Phrases at a time", selection: Binding(get: { phrasesPerPractice }, set: { count in
                phrasesPerPractice = count
                if count == Self.wholeSong, let first = analysis.phrases.first { selectPhrase(first.id) }
            })) {
                ForEach([1, 2, 4], id: \.self) { count in Text("\(count) phrase\(count == 1 ? "" : "s")").tag(count) }
                Text("Full song").tag(Self.wholeSong)
            }
            .labelsHidden().frame(width: 105)
            .help("Choose how many consecutive phrases to practice in one take")
            Picker("Mode", selection: $practiceMode) {
                ForEach(PracticeMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 260)
            .disabled(analysis.notes.isEmpty || customLoop?.target.notes.isEmpty == true)
            Toggle(isOn: $repeatsPhrase) { Label("Repeat", systemImage: "repeat") }
                .toggleStyle(.button).labelStyle(.iconOnly).help("Repeat practice range")
        }
        .disabled(controlledPractice || isPreparingPlayback || isScrubbing)
    }

    private func practiceMixer(_ analysis: SongAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Toggle(isOn: Binding(get: { guideEnabled }, set: { vocalsEnabled = $0 })) { Label("Vocals", systemImage: "person.wave.2") }
                    .disabled(controlledPractice || (practiceMode != .listen && !headphonesConfirmed))
                Toggle(isOn: $instrumentalEnabled) { Label("Instrumental", systemImage: "waveform") }
                    .disabled(controlledPractice || analysis.separation_mode == "isolated_vocal")
                Toggle("Metronome", isOn: $metronomeEnabled)
                    .disabled(controlledPractice || metronomeBPM(analysis) == nil)
                    .help(metronomeBPM(analysis).map { "Click with the song at \(Int($0.rounded())) BPM." } ?? "Tempo is unavailable for this song.")
                Spacer(minLength: 4)
                Button("Export MIDI…", systemImage: "square.and.arrow.up") { exportVocalMIDI(analysis) }
                    .buttonStyle(.bordered)
            }
            .toggleStyle(.switch).controlSize(.small)
            if practiceMode != .listen {
                Toggle("I'm using headphones — allow guide vocals", isOn: $headphonesConfirmed)
                    .disabled(controlledPractice)
                    .help("Use headphones to keep vocals and backing out of the microphone.")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(PitchLabDesign.accent.opacity(0.05))
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.65, 0.8, 0.9, 1.0], id: \.self) { rate in
                Button("\(Int(rate * 100))% speed") {
                    if rate != playback.rate && practiceMode != .listen && (playback.isPlaying || !liveContour.isEmpty) {
                        mixedSpeed = true
                    }
                    playback.setRate(rate)
                }
            }
        } label: { Label("\(Int(playback.rate * 100))%", systemImage: "speedometer") }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(controlledPractice || isPreparingPlayback)
    }

    private func practiceTransport(_ analysis: SongAnalysis) -> some View {
        HStack(spacing: 10) {
            Button(action: playSelectedPractice) {
                Label(counting.map { "Cancel · \($0)" } ?? (playback.isPlaying ? "Pause" : isPreparingPlayback ? "Preparing…" : practiceMode == .listen ? "Listen" : "Start"),
                      systemImage: playback.isPlaying ? "pause.fill" : isPreparingPlayback ? "hourglass" : "play.fill")
                    .frame(minWidth: 68)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.space, modifiers: [.command, .shift])
            .tint(practiceMode == .singAlong ? PitchLabDesign.successAction : PitchLabDesign.accent)
            .disabled((isPreparingPlayback && counting == nil) || isScrubbing || isAnalyzing || preparingKey)
            Button("Restart phrase", systemImage: "backward.end.fill") {
                playback.seek(to: selectedPracticePhrases.first?.start_time ?? 0)
                clearTake()
            }
            .labelStyle(.iconOnly).buttonStyle(.bordered).help("Restart phrase")
            .disabled(isPreparingPlayback || isScrubbing)
            PracticeWaveform(song: analysis, revision: analysisRevision, selection: selectedPracticePhrases, time: playback.currentTime,
                             tools: waveTools, bpm: metronomeBPM(analysis), setRange: setLoop,
                             scrubbing: $isScrubbing, seek: seekInSong)
                .disabled(isPreparingPlayback || controlledPractice)
            Toggle("A–B", isOn: $showLoopTools).toggleStyle(.button)
                .help("Waveform zoom, loop editor, count-in and speed steps")
                .onChange(of: showLoopTools) { _, shown in if !shown { waveTools.drawing = false } }
            Text("\(timeLabel(playback.currentTime)) / \(timeLabel(analysis.duration))")
                .font(PitchLabDesign.TypeStyle.technical).monospacedDigit().frame(minWidth: 94, alignment: .trailing)
            speedMenu
            Menu { PerformanceSettings() } label: { Label("Performance profile", systemImage: "gauge.with.dots.needle.50percent") }
                .labelStyle(.iconOnly).fixedSize().help("Performance profile and diagnostics")
            if focusing { focusButton }
            else {
                Toggle(isOn: $showMixer) { Label("Mixer", systemImage: "slider.horizontal.3") }
                    .toggleStyle(.button).help("Vocals, backing, headphones, metronome and MIDI export")
                Toggle(isOn: $showInspector) { Label("Practice panel", systemImage: "sidebar.right") }
                    .toggleStyle(.button).labelStyle(.iconOnly).help("Lesson, Today, Mastery and Lyrics")
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
    }

    private var practiceView: some View {
        VStack(spacing: 0) {
            if let analysis {
                if !focusing { practiceHeader(analysis) }
                Divider()
                practiceTransport(analysis)
                if showDiagnostics { DiagnosticsPanel(metrics: diagnostics, audio: audio) }
                if showLoopTools {
                    LoopControls(tools: $waveTools, duration: analysis.duration, time: playback.currentTime,
                        loop: customLoop, hasTempo: GuidedLoop.beatDuration(bpm: metronomeBPM(analysis), speed: 1) != nil,
                        busy: dailyBusy || controlledPractice, setRange: setLoop, clear: clearLoop)
                        .disabled(isScrubbing || isPreparingPlayback)
                }
                if showMixer && !focusing { practiceMixer(analysis).disabled(isPreparingPlayback) }
                Divider()
                HStack(spacing: 8) {
                    practiceNavigation(analysis)
                    Spacer(minLength: 0)
                    if retest != nil {
                        Button("Song retest", action: revealLesson)
                    } else if let comparison {
                        Button(comparison.step.title, action: revealLesson).lineLimit(1)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                HStack(spacing: 8) {
                    Image(systemName: modeSymbol).foregroundStyle(modeColor)
                    Text(modeDescription).font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    if practiceMode != .listen {
                        Label(guideEnabled ? "Guide on · headphones" : "Guide muted", systemImage: "headphones")
                            .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(PitchLabDesign.warmAction)
                            .help("Use headphones to avoid microphone bleed. Open Mixer to change guide settings.")
                    }
                    if isMonitoring { microphoneCue }
                }
                .padding(.horizontal, 16).padding(.bottom, 7)
                Divider()
                HStack(spacing: 0) {
                    let phrases = selectedPracticePhrases
                    let rolling = rollingViewport
                    let span = rolling ? 12 : phraseViewportDuration
                    PracticeRoll(song: analysis, revision: analysisRevision, phrases: phrases,
                                 groupSize: phrasesPerPractice, octaves: matchOctaves,
                                 playback: playback, diagnostics: showDiagnostics ? diagnostics : nil,
                                 trace: { liveTake.trace }, duration: span,
                                 start: rolling ? nil : phrases.first?.start_time, seek: seekInSong)
                    .id("\(analysisRevision):\(customLoop?.target.id ?? selectedPhraseID):\(phrasesPerPractice):\(matchOctaves)")
                    .allowsHitTesting(!isPreparingPlayback && !controlledPractice)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showInspector && !focusing {
                        Divider()
                        practiceInspector(analysis)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !focusing || score != nil || feedback.previousPass != nil || feedback.missedVoice || (!playback.isPlaying && !liveContour.isEmpty) {
                    Divider()
                    practiceFeedbackFooter
                }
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

    private func practiceInspector(_ analysis: SongAnalysis) -> some View {
        VStack(spacing: 0) {
            Picker("Practice panel", selection: $practiceSidebarTab) {
                ForEach(PracticeSidebarTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(10)
            Divider()
            if customLoop != nil && practiceSidebarTab != .lyrics {
                ScrollView {
                    PracticeGuideView(difficulty: songDifficulty, phrases: selectedPracticePhrases, rate: playback.rate,
                        score: score ?? feedback.previousPass, canPreview: !dailyBusy) { note in
                        playback.previewNote(note, vocalURL: URL(fileURLWithPath: analysis.vocal_stem))
                    }.padding(10)
                }
                Button("Return to phrase practice", action: clearLoop).disabled(dailyBusy).padding()
            } else if practiceSidebarTab == .mastery {
                masteryPanel(analysis)
            } else if practiceSidebarTab == .today && !controlledPractice {
                dailyPanel(analysis)
            } else if practiceSidebarTab != .lyrics, let phrase = selectedPhrase {
                lessonPanel(analysis, phrase: phrase)
            } else if practiceSidebarTab == .lyrics {
                LyricsAndNotesPanel(
                    notes: analysis.notes,
                    techniqueMarkers: analysis.technique_markers ?? [],
                    songDuration: analysis.duration,
                    currentTime: playback.currentTime,
                    lyricsText: Binding(get: { lyricsText }, set: { value in
                        if self.analysis?.file_hash == analysis.file_hash { lyricsText = value }
                    }),
                    onSeek: seekInSong,
                    onTranscribeLocally: { try await transcribeLyricsLocally(originalSong ?? analysis) },
                    onSyncSuppliedLyrics: { text in try await transcribeLyricsLocally(originalSong ?? analysis, suppliedLyrics: text) }
                )
                .id(analysis.file_hash)
            }
        }
        .frame(minWidth: 320, idealWidth: 340, maxWidth: 360, maxHeight: .infinity)
        .background(.bar)
    }

    private func phraseStep(_ step: Int, in song: SongAnalysis) -> some View {
        let index = (song.phrases.firstIndex { $0.id == selectedPhraseID } ?? 0) + step
        let title = step < 0 ? "Previous phrase" : "Next phrase"
        return Button(title, systemImage: step < 0 ? "chevron.left" : "chevron.right") {
            guard song.phrases.indices.contains(index) else { return }
            selectPhrase(song.phrases[index].id)
        }
        .labelStyle(.iconOnly).help(title)
        .disabled(!song.phrases.indices.contains(index) || isPreparingPlayback)
    }

    private var selectedPhrase: PracticePhrase? {
        guard let analysis else { return nil }
        return analysis.phrases.first(where: { $0.id == selectedPhraseID }) ?? analysis.phrases.first
    }

    private var selectedPracticePhrases: [PracticePhrase] {
        if let customLoop { return [customLoop.target] }
        guard let analysis,
              let index = analysis.phrases.firstIndex(where: { $0.id == selectedPhraseID }) ?? analysis.phrases.indices.first else { return [] }
        if phrasesPerPractice == Self.wholeSong { return analysis.phrases }
        return Array(analysis.phrases[index..<min(analysis.phrases.count, index + phrasesPerPractice)])
    }

    private var rollingViewport: Bool { (customLoop != nil || phrasesPerPractice == Self.wholeSong) && phraseViewportDuration > 12 }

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
        if let customLoop {
            let target = customLoop.target
            let detail = target.notes.isEmpty ? "No target notes · Listen only" : "Drill only · not saved to history or mastery"
            return String(format: "A–B %.2f–%.2f s · %@", target.start_time, target.end_time, detail)
        }
        if analysis?.notes.isEmpty == true { return "No vocal notes found. Listen only; scoring is unavailable." }
        if practiceMode != .listen && !guideEnabled && (!instrumentalEnabled || analysis?.separation_mode == "isolated_vocal") {
            return "No backing audio. Follow the playhead or use headphones and enable Vocals."
        }
        return switch practiceMode {
        case .listen: "Follow the highlighted notes. Hum the melody before trying the words."
        case .match: "Use the live pitch cues. Try 80% speed for difficult changes."
        case .singAlong: "Sing through the phrase. Review your pitch and timing at the end."
        }
    }

    @ViewBuilder private var microphoneCue: some View {
        if let counting {
            Text("Count-in · \(counting)")
        } else if isPreparingPlayback {
            Label("Measuring room noise · stay quiet", systemImage: "mic")
        } else {
            guidanceCue
        }
    }

    @ViewBuilder private var guidanceCue: some View {
        let state = playback.isAdvancing ? liveTake.guidance.state(at: ProcessInfo.processInfo.systemUptime) : .waiting
        switch state {
        case .waiting:
            Label("Mic active · waiting for voice", systemImage: "mic")
                .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
        case .listening:
            Label("Listening…", systemImage: "waveform")
        case .rest:
            if practiceMode == .match {
                Label("Rest", systemImage: "music.quarternote.3")
            } else if let point = liveContour.last {
                Label("Mic · \(liveNoteName(point.f0))", systemImage: "mic.fill")
            }
        case .cue(let cue):
            let hint = cue.direction == .inTune ? "In tune" : cue.direction == .higher ? "Sing higher" : "Sing lower"
            let symbol = cue.direction == .inTune ? "checkmark.circle" : cue.direction == .higher ? "arrow.up" : "arrow.down"
            Label("\(cue.noteName) · \(hint) · \(Int(abs(cue.cents).rounded()))¢", systemImage: symbol)
                .font(PitchLabDesign.TypeStyle.detail.weight(.semibold)).monospacedDigit()
                .foregroundStyle(cue.direction == .inTune ? PitchLabDesign.successAction : PitchLabDesign.warmAction)
        }
    }

    private func liveNoteName(_ frequency: Double) -> String {
        guard frequency.isFinite, frequency > 0 else { return "—" }
        let midi = Int((69 + 12 * log2(frequency / 440)).rounded())
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[(midi % 12 + 12) % 12])\(midi / 12 - 1)"
    }

    private var dailyBusy: Bool {
        playback.isPlaying || isMonitoring || isPreparingPlayback || feedback.isScoring || isAnalyzing
            || exercise != nil || showKeyPicker || isScrubbing
    }

    private func masteryPanel(_ song: SongAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if controlledPractice {
                    Text("Finish or end your comparison or retest in Lesson first.")
                } else if matchOctaves {
                    Text("Turn off other-octave matching in Settings to track exact pitches.")
                } else if practiceMode == .listen {
                    Text("Mastery uses complete Match or Sing Along takes. Switching modes won't start the microphone.")
                    Button("Show Match progress") { practiceMode = .match }.disabled(dailyBusy)
                } else if let activeSongID {
                    let unfinished = score == nil && !liveContour.isEmpty
                    if unfinished && !dailyBusy { Text("Finish or restart this take before choosing another target.") }
                    SongMasteryView(song: song, songID: activeSongID, steps: keySteps, rate: playback.rate,
                                    mode: practiceMode.rawValue, level: practiceLevel, revision: rangeRevision,
                                    selected: selectedPhraseID, count: selectedPracticePhrases.count,
                                    guideEnabled: guideEnabled, prepare: prepareMastery)
                        .disabled(dailyBusy || unfinished)
                } else { Text("Open a saved song to track mastery.") }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
    }

    private func prepareMastery(_ target: SongMastery.Selection) {
        guard !dailyBusy, !controlledPractice, !matchOctaves, practiceMode != .listen,
              score != nil || liveContour.isEmpty, let phrases = analysis?.phrases,
              phrases.indices.contains(target.start), target.count > 0,
              target.count <= phrases.count - target.start else { return }
        repeatsPhrase = false
        // Close the headphone gate without changing the saved track preferences.
        if target.muteGuide { headphonesConfirmed = false }
        phrasesPerPractice = target.count == phrases.count && target.count > 1 ? Self.wholeSong : target.count
        selectPhrase(phrases[target.start].id)
    }

    private func dailyPanel(_ song: SongAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if matchOctaves {
                    Text("Turn off other-octave matching in Settings to compare exact pitches in Today.")
                } else if score == nil && !liveContour.isEmpty && !dailyBusy {
                    Text("Finish or restart the current take before starting today's plan.")
                } else if practiceMode == .listen || repeatsPhrase || phrasesPerPractice != 1 {
                    Text("Practice one phrase at a time with Repeat off. Today uses saved takes in your current key.")
                    Button("Set up single-phrase practice") {
                        if practiceMode == .listen { practiceMode = .match }
                        repeatsPhrase = false
                        phrasesPerPractice = 1
                    }.disabled(dailyBusy)
                    Text("This doesn't start the microphone.").font(.caption)
                } else if let activeSongID {
                    DailyPracticeView(song: song, songID: activeSongID, steps: keySteps,
                                      mode: practiceMode.rawValue, level: practiceLevel, revision: rangeRevision,
                                      preview: { playback.previewNote($0, vocalURL: URL(fileURLWithPath: song.vocal_stem)) },
                                      practice: startDailyActivity,
                                      rateComfort: { rateComfort($0, session: $1) })
                        .disabled(dailyBusy)
                } else {
                    Text("Open a saved song to start today's plan.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
    }

    private func startDailyActivity(_ session: DailyPracticePlan.Session, drill: CorrectiveExercise?) {
        guard !dailyBusy, !controlledPractice, !matchOctaves, !repeatsPhrase, phrasesPerPractice == 1,
              practiceMode != .listen, score != nil || liveContour.isEmpty,
              analysis?.phrases.contains(where: { $0.id == session.phrase.id }) == true else { return }
        selectPhrase(session.phrase.id)
        playback.setRate(session.rate)
        if let drill {
            guard drill.context == keyContext else { return }
            exercise = drill
        } else {
            playSelectedPractice()
        }
    }

    private func lessonPanel(_ analysis: SongAnalysis, phrase: PracticePhrase) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                let busy = playback.isPlaying || isMonitoring || isPreparingPlayback || feedback.isScoring || isAnalyzing
                let result = feedbackSession?.result ?? score
                if let retest {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Song retest · \(retest.label)").bold()
                        Text("Sing the same words from the beginning. Finish the selection to compare this note.")
                        Button("Retest phrase", action: playSelectedPractice).disabled(busy)
                        Button("Cancel retest") { self.retest = nil }.disabled(busy)
                    }.font(.caption).padding(10)
                } else {
                    if let review = result?.exerciseReview { ExerciseReviewView(review: review).padding(10) }
                    if !busy, !repeatsPhrase, !matchOctaves, practiceMode != .listen,
                       let context = keyContext, context.rate != nil,
                       (score != nil && result?.keyContext == context) ||
                        (result == nil && comparison == nil && liveContour.isEmpty && !skippedStart) {
                        LessonExerciseCard(fileHash: analysis.file_hash, context: context,
                                           notes: selectedPracticePhrases.flatMap(\.notes), revision: rangeRevision,
                                           score: result, baselineID: feedbackSession?.id, sing: playSelectedPractice) { plan in
                            playback.stopNotePreview()
                            exercise = plan
                        }
                    }
                    ComparisonCard(comparison: comparison, setupHint: comparisonHint,
                                   result: result, busy: busy,
                                   start: startComparison, advance: advanceComparison, end: endComparison)
                }
                PracticeGuideView(difficulty: songDifficulty, phrases: selectedPracticePhrases,
                                  rate: playback.rate, score: score ?? feedback.previousPass,
                                  canPreview: !playback.isPlaying && !isPreparingPlayback && !isMonitoring) { note in
                    playback.previewNote(note, vocalURL: URL(fileURLWithPath: analysis.vocal_stem))
                }
                PhraseTeacherCard(
                    phrase: phrase,
                    phraseNumber: (analysis.phrases.firstIndex(where: { $0.id == phrase.id }) ?? 0) + 1,
                    markers: (analysis.technique_markers ?? []).filter { $0.start_time < phrase.end_time && $0.end_time >= phrase.start_time }.prefix(4).map { $0 },
                    bpm: metronomeBPM(analysis),
                    onSeek: seekInSong,
                    onGenerate: { try await generatePhraseLesson(phrase: phrase, analysis: analysis) }
                )
            }
            .padding(10)
        }
        .id(analysis.vocal_stem + phrase.id)
    }

    private func prepareRetest(_ plan: CorrectiveExercise) {
        guard plan.complete, plan.context == keyContext, plan.groupID == comparison?.id,
              let first = selectedPracticePhrases.first else { return }
        clearTake()
        playback.seek(to: first.start_time)
        retest = plan
    }

    private var comparisonHint: String? {
        if comparison != nil { return nil }
        if practiceMode == .listen { return "Choose Match or Sing Along to start." }
        if repeatsPhrase || matchOctaves { return "Turn off Repeat phrase and other-octave matching first." }
        if mixedSpeed { return "Restart the phrase to begin at one speed." }
        if score == nil && !liveContour.isEmpty { return "Finish or restart your current take first." }
        guard activeSongID != nil, selectedPracticePhrases.contains(where: { phrase in
            phrase.notes.contains { $0.duration >= 0.2 && $0.average_confidence >= 0.6 }
        }) else { return "Choose a selection with a reliable note at least 0.2 seconds long." }
        return nil
    }

    private func startComparison() {
        guard comparison == nil, comparisonHint == nil, let context = keyContext,
              let drill = GuidedComparison(context: context, notes: selectedPracticePhrases.flatMap(\.notes)) else { return }
        comparison = drill
        prepareStep(drill)
    }

    private func advanceComparison() {
        guard var drill = comparison, let result = feedbackSession?.result ?? score,
              drill.advance(using: result) else { return }
        comparison = drill
        prepareStep(drill)
    }

    private func prepareStep(_ drill: GuidedComparison) {
        clearTake()
        playback.setRate(drill.step.rate)
        if let first = selectedPracticePhrases.first { playback.seek(to: first.start_time) }
    }

    private func endComparison() {
        retest = nil
        guard let drill = comparison else { return }
        comparison = nil
        playback.pause()
        stopPitchCapture()
        clearTake()
        playback.setRate(drill.originalRate)
        if let first = selectedPracticePhrases.first { playback.seek(to: first.start_time) }
    }

    private var keyContext: PracticeKeyContext? {
        guard customLoop == nil, let activeSongID else { return nil }
        return PracticeKeyContext(songID: activeSongID, phrases: selectedPracticePhrases.map(\.id), steps: keySteps,
                                  rate: mixedSpeed ? nil : playback.rate, tolerance: practiceLevel,
                                  mode: practiceMode.rawValue, matchOctaves: matchOctaves)
    }

    private func keyControl(_ song: SongAnalysis) -> some View {
        let context = keyContext
        let next = keyProgress.next(for: context, goal: goalSteps)
        let offset = keySteps == 0 ? "" : String(format: " (%+d)", keySteps)
        let title = (song.estimated_key ?? "Key") + offset
        return Button {
            playback.stopNotePreview()
            showKeyPicker = true
        } label: {
            Label(next == nil ? title : "\(title) · Comfortable?", systemImage: "music.note")
        }
        .buttonStyle(.bordered)
        .help("Choose the practice key and goal between takes")
        .disabled(controlledPractice || song.notes.isEmpty || playback.isPlaying || isMonitoring || feedback.isScoring || isPreparingPlayback || isAnalyzing)
        .popover(isPresented: $showKeyPicker) {
            if let originalSong {
                VStack(alignment: .leading, spacing: 0) {
                    RangeProgressView(rate: playback.rate, level: practiceLevel, revision: rangeRevision,
                                      targets: Set(selectedPracticePhrases.flatMap(\.notes).map(\.midi_note)))
                        .frame(maxWidth: 380).padding(.horizontal, 18)
                    PracticeKeyPicker(original: originalSong, profile: profile, current: keySteps, goal: goalSteps,
                                      streak: keyProgress.count(for: context), next: next, matchOctaves: matchOctaves,
                                      busy: isPreparingPlayback, preview: previewKey, stopPreview: stopKeyPreview,
                                      apply: applyKey, stay: { keyProgress = KeyProgress(); showKeyPicker = false })
                }
            }
        }
    }

    private func stopKeyPreview() {
        previewTicket = nil
        playback.stopNotePreview()
        keyPreview = nil
    }

    private func previewKey(_ steps: Int) {
        guard let originalSong, let phrase = selectedPhrase, !isPreparingPlayback, !playback.isPlaying,
              !isMonitoring, phrase.end_time > phrase.start_time else { return }
        stopKeyPreview()
        let range = phrase.start_time...phrase.end_time
        if steps == 0 || steps == keySteps {
            let path = steps == 0 ? originalSong.vocal_stem : (analysis ?? originalSong).vocal_stem
            playback.previewVocal(URL(fileURLWithPath: path), range: range)
            return
        }
        let ticket = UUID()
        previewTicket = ticket
        isPreparingPlayback = true
        Task { @MainActor in
            defer { isPreparingPlayback = false }
            do {
                let preview = try await PracticeKeyRender.preview(original: originalSong, steps: steps, range: range)
                guard previewTicket == ticket, showKeyPicker, selection == .practice, selectedPhraseID == phrase.id else { return }
                keyPreview = preview
                playback.previewVocal(preview.voice, range: 0...(phrase.end_time - phrase.start_time))
            } catch {
                guard previewTicket == ticket else { return }
                showKeyPicker = false
                importErrorTitle = "Could not preview key"
                importError = error.localizedDescription
            }
        }
    }

    private func applyKey(_ steps: Int, goal: Int) {
        guard let originalSong, let activeSongID, !isPreparingPlayback, !playback.isPlaying, !isMonitoring,
              PracticeKey.offsets.contains(steps), PracticeKey.offsets.contains(goal) else { return }
        showKeyPicker = false
        stopKeyPreview()
        isPreparingPlayback = true
        preparingKey = steps != 0 && steps != keySteps
        Task { @MainActor in
            defer { isPreparingPlayback = false; preparingKey = false }
            do {
                if steps != keySteps {
                    let (song, files) = try await PracticeKeyRender.prepare(original: originalSong, steps: steps)
                    guard self.activeSongID == activeSongID else { return }
                    // Publish the new audio and targets together, only after a successful render.
                    exitLoop()
                    clearTake()
                    playback.load(url: URL(fileURLWithPath: song.original_mix_path ?? song.vocal_stem))
                    playback.seek(to: selectedPhrase?.start_time ?? 0)
                    keyRender = files
                    analysis = song
                    analysisRevision = UUID()
                    songDifficulty = SongDifficulty(notes: song.notes)
                    keySteps = steps
                    keyProgress = KeyProgress()
                }
                goalSteps = goal
                UserDefaults.standard.set([steps, goal], forKey: "pitchlab.keys.\(activeSongID.uuidString)")
            } catch {
                importErrorTitle = "Practice key unchanged"
                importError = error.localizedDescription
            }
        }
    }

    private func practiceHeader(_ analysis: SongAnalysis) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent)
                    .font(PitchLabDesign.TypeStyle.section).lineLimit(1)
                Text("\(analysis.phrases.count) phrases · \(analysis.notes.count) notes · \(timeLabel(analysis.duration))\(songDifficulty.map { " · \($0.level.rawValue) (est.)" } ?? "")")
                    .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
            }
            keyControl(analysis)
            Label(tempoLabel(analysis), systemImage: "metronome")
                .font(PitchLabDesign.TypeStyle.detail.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                .background(.quaternary.opacity(0.55), in: Capsule())
                .help("Tempo detection can report half-time or double-time. Lower and higher pulse estimates are shown.")
            Spacer()
            Button("Performance…", systemImage: "record.circle") {
                stopKeyPreview()
                showPerformance = true
            }
            .disabled(dailyBusy || controlledPractice || preparingKey || activeSongID == nil || analysis.phrases.isEmpty
                      || (score == nil && !liveContour.isEmpty))
            .help("Record or review a full song between takes. Ordinary practice never records audio.")
            focusButton
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    private var practiceFeedbackFooter: some View {
        let displayed = score ?? feedback.previousPass
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if let score = displayed {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(feedback.previousPass == nil ? "Overall" : "Last repeat") \(Int(score.overallScore))%  ·  Pitch \(Int(score.pitchAccuracy))%  ·  Timing \(Int(score.timingAccuracy))%  ·  Coverage \(Int(score.durationAccuracy))%")
                            .font(PitchLabDesign.TypeStyle.detail.weight(.semibold))
                        Text(score.feedback).font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                    }
                } else if feedback.missedVoice && liveContour.isEmpty {
                    Text("No voice detected on the last pass. Check the microphone and input channel in Settings, then try again.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(PitchLabDesign.warmAction)
                } else if practiceMode == .listen {
                    Text(analysis?.notes.isEmpty == true ? "You can still listen to this recording." : "Ready to sing? Choose Match to practice with live pitch cues.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary)
                } else if playback.isPlaying && !liveContour.isEmpty {
                    Text("Listening to your attempt… Evaluation is ready when the phrase ends.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(liveContour.isEmpty ? "Sing through the highlighted notes. Scoring is automatic at the end." : "Take captured. Evaluate this phrase for note-by-note feedback.")
                        .font(PitchLabDesign.TypeStyle.detail).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if let displayed, let id = GuidedLoop.weakest(displayed.noteResults), !controlledPractice {
                    Button("Loop weakest") { isolateNote(id) }.disabled(dailyBusy)
                }
                if displayed != nil, let feedbackSession, !playback.isPlaying {
                    comfortMenu(feedbackSession)
                }
                if displayed?.lesson != nil, practiceSidebarTab != .lesson || !showInspector || focusing {
                    Button("Exercise", action: revealLesson)
                }
                if score != nil || (feedback.missedVoice && liveContour.isEmpty && !playback.isPlaying) {
                    Button("Try again", systemImage: "arrow.counterclockwise", action: playSelectedPractice)
                        .buttonStyle(.borderedProminent).disabled(isPreparingPlayback)
                } else if practiceMode != .listen && !playback.isPlaying && !liveContour.isEmpty {
                    Button(feedback.isScoring ? "Scoring…" : "Evaluate Phrase", systemImage: "checkmark") { evaluate() }
                        .buttonStyle(.borderedProminent).tint(PitchLabDesign.successAction)
                        .disabled(feedback.isScoring)
                }
            }
            if let score = displayed, !focusing {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        Text(playback.isPlaying ? "Pause to hear notes" : "Click to hear")
                            .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                        ForEach(Array(score.noteResults.enumerated()), id: \.element.id) { index, note in
                            Button {
                                guard let analysis, let target = selectedPracticePhrases.flatMap(\.notes).first(where: { $0.id == note.id }) else { return }
                                playback.previewNote(target, vocalURL: URL(fileURLWithPath: analysis.vocal_stem))
                            } label: { noteFeedbackChip(note, number: index + 1) }
                            .buttonStyle(.plain).disabled(playback.isPlaying || isPreparingPlayback || isMonitoring)
                            .contextMenu {
                                Button("Loop this note") { isolateNote(note.id) }.disabled(controlledPractice || dailyBusy)
                            }
                            .help("Hear note \(index + 1) in the practice key")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 11)
    }

    private func noteFeedbackChip(_ note: NotePracticeResult, number: Int) -> some View {
        let hasPitch = note.voicedFrameCount > 0
        let color = hasPitch ? (note.pitchAccuracy >= 80 && note.coverage >= 60 ? PitchLabDesign.successAction : PitchLabDesign.warmAction) : Color.secondary
        let cents = Int(note.averageSignedCents.rounded())
        let result = hasPitch ? "\(Int(note.pitchAccuracy.rounded()))% in tune · \(cents > 0 ? "+" : "")\(cents)¢" : "Not heard"
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(number) · \(note.noteName)").font(PitchLabDesign.TypeStyle.caption.weight(.semibold))
            Text(result).font(PitchLabDesign.TypeStyle.technical).foregroundStyle(color)
        }
        .help(hasPitch ? "Average \(Int(note.averageSignedCents.rounded()))¢ · \(Int(note.coverage.rounded()))% heard" : "Not heard")
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func clearTake() {
        playback.stopNotePreview()
        practicePass = PracticePass(guideEnabled: playback.isPlaying && guideEnabled)
        mixedSpeed = false
        skippedStart = false
        feedbackSession = nil
        liveTake = LiveTake()
        feedback = PracticeFeedback()
    }

    private func setLoop(_ a: Double, _ b: Double) {
        guard !dailyBusy, !controlledPractice, let analysis,
              let loop = GuidedLoop(a, b, duration: analysis.duration, notes: analysis.notes) else { return }
        if loop.target.notes.isEmpty { practiceMode = .listen }
        if customLoop == nil { repeatsPhrase = true }
        customLoop = loop
        waveTools.drawing = false
        waveTools.center = (loop.target.start_time + loop.target.end_time) / 2
        showLoopTools = true
        clearTake()
        playback.seek(to: loop.target.start_time)
    }

    private func isolateNote(_ id: String) {
        guard !dailyBusy, !controlledPractice, let analysis,
              let note = selectedPracticePhrases.flatMap(\.notes).first(where: { $0.id == id }) else { return }
        let end = min(analysis.duration, max(note.end_time, note.start_time + 0.1))
        setLoop(min(note.start_time, end - 0.1), end)
        repeatsPhrase = true
    }

    private func exitLoop() {
        waveTools.drawing = false
        guard customLoop != nil else { return }
        customLoop = nil
        repeatsPhrase = false
        waveTools.stepSpeed = false
    }

    private func clearLoop() {
        exitLoop()
        clearTake()
        let start = selectedPhrase?.start_time ?? 0
        waveTools.center = start
        playback.seek(to: start)
    }

    private func selectPhrase(_ id: String, at time: Double? = nil) {
        guard let analysis, let index = analysis.phrases.firstIndex(where: { $0.id == id }) else { return }
        exitLoop()
        if id != selectedPhraseID { endComparison() }
        if index != 0 && phrasesPerPractice == Self.wholeSong { phrasesPerPractice = 1 }
        let phrase = analysis.phrases[index]
        waveTools.center = time ?? phrase.start_time
        selectedPhraseID = id
        clearTake()
        skippedStart = (time ?? phrase.start_time) > phrase.start_time
        if let activeSongID { savePosition(activeSongID, phrase: index + 1) }
        if playback.isPlaying, let last = selectedPracticePhrases.last {
            playback.play(range: phrase.start_time...last.end_time, repeats: repeatsPhrase, from: time ?? phrase.start_time)
        } else {
            playback.seek(to: time ?? phrase.start_time)
        }
    }

    private func seekInSong(_ seconds: Double) {
        guard let analysis, !isPreparingPlayback, !controlledPractice else { return }
        if isScrubbing { playback.previewSeek(to: seconds); return }
        if let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last,
           seconds >= first.start_time, seconds < last.end_time {
            clearTake()
            skippedStart = seconds > first.start_time
            playback.seek(to: seconds)
        } else if let phrase = analysis.phrases.first(where: { seconds < $0.end_time }) ?? analysis.phrases.last {
            selectPhrase(phrase.id, at: max(phrase.start_time, min(seconds, phrase.end_time)))
        }
    }

    private func playSelectedPractice() {
        if counting != nil { cancelCountIn(); return }
        guard let analysis, exercise == nil, !showPerformance else { return }
        if playback.isPlaying {
            playback.pause(); stopPitchCapture(); return
        }
        guard !isPreparingPlayback, !controlledPractice || !feedback.isScoring else { return }
        waveTools.drawing = false
        guard let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last else { return }
        playback.stopNotePreview()
        // Starting another take after a completed score must not mix old and new samples.
        // Keep the contour when resuming a paused take mid-phrase.
        if score != nil || feedback.isScoring || (feedback.missedVoice && liveContour.isEmpty) || (retest != nil && skippedStart) {
            playback.seek(to: first.start_time)
            clearTake()
        } else if playback.currentTime < first.start_time || playback.currentTime >= last.end_time {
            clearTake()
        }
        guard guideEnabled || (instrumentalEnabled && analysis.separation_mode != "isolated_vocal") || practiceMode != .listen else {
            importErrorTitle = "No playback tracks enabled"
            importError = "Turn on Vocals or Instrumental to hear the selected phrase."
            return
        }
        let comparisonID = comparison?.id
        isPreparingPlayback = true
        Task { @MainActor in
            defer { isPreparingPlayback = false }
            do {
                try await playback.load(
                    vocalURL: URL(fileURLWithPath: analysis.vocal_stem),
                    instrumentalURL: URL(fileURLWithPath: analysis.instrumental_stem),
                    originalURL: analysis.original_mix_path.map { URL(fileURLWithPath: $0) },
                    vocalsEnabled: guideEnabled,
                    instrumentalEnabled: instrumentalEnabled
                )
            } catch {
                importErrorTitle = "Could not prepare song tracks"
                importError = error.localizedDescription
                return
            }
            guard comparisonID == comparison?.id, selection == .practice, self.analysis?.vocal_stem == analysis.vocal_stem else { return }
            applyTracks()
            if practiceMode == .listen {
                stopPitchCapture()
            } else if !isMonitoring {
                guard startPitchCapture() else { return }
                let attempt = captureID
                try? await Task.sleep(for: .seconds(AudioEngineManager.roomToneSeconds))
                guard captureID == attempt, isMonitoring else { return }
            }
            // Selection or mode can change while loading tracks or measuring the room.
            guard !Task.isCancelled, selection == .practice, comparisonID == comparison?.id,
                  self.analysis?.vocal_stem == analysis.vocal_stem,
                  let first = selectedPracticePhrases.first, let last = selectedPracticePhrases.last else {
                stopPitchCapture()
                return
            }
            let beat = waveTools.countIn && !controlledPractice
                ? GuidedLoop.beatDuration(bpm: metronomeBPM(analysis), speed: playback.rate) : nil
            if metronomeEnabled || beat != nil {
                do { try audio.startMetronome() }
                catch {
                    stopPitchCapture()
                    metronomeEnabled = false
                    importErrorTitle = "Metronome unavailable"
                    importError = "Could not start the metronome: \(error.localizedDescription)"
                    return
                }
            }
            if let beat {
                let start = ProcessInfo.processInfo.systemUptime + 0.05
                for i in 0..<4 {
                    let host = AVAudioTime.hostTime(forSeconds: start + beat * Double(i))
                    audio.scheduleMetronomeClick(atHostTime: host, accented: i == 0)
                }
                for i in 1...4 {
                    counting = 5 - i
                    let delay = start + beat * Double(i) - ProcessInfo.processInfo.systemUptime
                    try? await Task.sleep(for: .seconds(max(0, delay)))
                    guard counting != nil, !Task.isCancelled, selection == .practice else { cancelCountIn(); return }
                }
                counting = nil
                if !metronomeEnabled { audio.stopMetronome() }
            }
            practicePass.observeGuide(guideEnabled)
            playback.play(range: first.start_time...last.end_time, repeats: repeatsPhrase,
                          stepSpeed: customLoop != nil && waveTools.stepSpeed)
        }
    }

    private func cancelCountIn() {
        guard counting != nil else { return }
        counting = nil
        audio.stopMetronome()
        stopPitchCapture()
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
        diagnostics.reset()
        let attempt = UUID()
        captureID = attempt
        let defaults = UserDefaults.standard
        let key = AudioDeviceManager.timingKey(input: defaults.string(forKey: "pitchlab.audioInputUID") ?? "",
                                               output: defaults.string(forKey: "pitchlab.audioOutputUID") ?? "")
        liveTake.guidance = LivePitchGuidance()
        audio.onLivePitchSampleDetected = { f0, confidence, sampleHostTime in
            guard f0.isFinite, f0 > 0, confidence >= 0.65 else { return }
            DispatchQueue.main.async {
                guard self.captureID == attempt, self.isMonitoring, self.practiceMode != .listen,
                      !self.isScrubbing, let song = self.analysis,
                      let alignedTime = self.playback.captureTime(for: sampleHostTime) else { return }
                if self.showDiagnostics { self.diagnostics.delivered(sampleTime: sampleHostTime) }
                let take = self.liveTake
                if take.targets == nil {
                    take.targets = self.selectedPracticePhrases
                    take.rolling = self.rollingViewport
                }
                guard let phrases = take.targets else { return }
                guard phrases.contains(where: { alignedTime >= $0.start_time - 1.05 && alignedTime <= $0.end_time + 1.05 }) else { return }
                take.samples.append((time: alignedTime, f0: Double(f0)))
                let activeNotes = phrases.first { alignedTime >= $0.start_time && alignedTime < $0.end_time }?.notes ?? []
                let level = self.practiceLevel
                let cue = PitchScorer.guidance(at: alignedTime, userHz: Double(f0),
                    notes: activeNotes, reference: song.pitch_contour,
                    tolerance: level, matchOctaves: self.matchOctaves)
                take.trace.append(time: alignedTime, hz: Double(f0), cue: cue, level: level, rolling: take.rolling)
                take.guidance.observe(self.practiceMode == .match ? cue : nil, at: sampleHostTime)
            }
        }
        do {
            try audio.startLiveInputMonitoring(channel: inputChannel)
            playback.practiceInput = audio
            playback.captureTiming = PracticeCaptureTiming(milliseconds: defaults.integer(forKey: key))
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
        headphonesConfirmed = false
        try audio.selectMetronomeOutputDevice(uniqueID: uniqueID)
        playback.setOutputDevice(uniqueID: uniqueID)
    }

    private func stopPitchCapture() {
        captureID = UUID()
        audio.onLivePitchSampleDetected = nil
        playback.practiceInput = nil
        playback.captureTiming = nil
        liveTake.guidance = LivePitchGuidance()
        guard isMonitoring else { return }
        audio.stop()
        isMonitoring = false
    }

    private func comfortMenu(_ session: PracticeSession) -> some View {
        let label = session.result.feltComfortable.map { $0 ? "Comfortable" : "Not comfortable" } ?? "How did it feel?"
        return Menu {
            Button("Comfortable") { rateComfort(true, session: session) }
            Button("Not comfortable") { rateComfort(false, session: session) }
            if session.result.feltComfortable != nil {
                Button("Clear rating") { rateComfort(nil, session: session) }
            }
        } label: { Text(label) }
        .fixedSize().controlSize(.small)
        .help("Optional rating for this whole take. It never changes your score.")
    }

    private func rateComfort(_ value: Bool?, session: PracticeSession) {
        do {
            let updated = try PracticeSessionStore().setComfort(value, for: session)
            if let index = savedSessions.firstIndex(where: { $0.id == session.id }) { savedSessions[index] = updated }
            if feedbackSession?.id == session.id { feedbackSession = updated }
            if value == false { keyProgress.markUncomfortable(sessionID: session.id) }
            rangeRevision = UUID()
        } catch {
            importErrorTitle = "Could not save comfort rating"
            importError = error.localizedDescription
        }
    }

    private var progressView: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            pageHeading("Progress", subtitle: "Review saved phrase scores and pitch feedback.")
            if let score = score ?? savedSessions.first?.result {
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
            VocalCoachView(revision: rangeRevision, prepare: prepareCoaching)
                .disabled(dailyBusy || controlledPractice || preparingKey)
            if !savedSessions.isEmpty {
                RangeProgressView(rate: playback.rate, level: practiceLevel, revision: rangeRevision)
                Text("Practice history").font(PitchLabDesign.TypeStyle.section).padding(.top, 6)
                ForEach(savedSessions) { session in
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").foregroundStyle(PitchLabDesign.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.songName).font(PitchLabDesign.TypeStyle.detail.weight(.semibold))
                            if let key = session.result.keyContext {
                                let offset = key.steps == 0 ? "Original key" : String(format: "%+d semitones", key.steps)
                                let speed = key.rate.map { "\(Int(($0 * 100).rounded()))% speed" } ?? "Mixed speed"
                                Text("\(offset) · \(speed)").font(.caption).foregroundStyle(.secondary)
                            }
                            Text("\(session.phraseName) · \(session.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(PitchLabDesign.TypeStyle.caption).foregroundStyle(.secondary)
                            if let usedGuide = session.result.usedVocalGuide {
                                Text(usedGuide ? "Vocal guide used" : "Vocal guide off throughout").font(.caption)
                            }
                            if session.result.completedSelection == true { comfortMenu(session) }
                            if let review = session.result.exerciseReview {
                                DisclosureGroup("Song retest · \(review.label)") {
                                    ExerciseReviewView(review: review)
                                }.font(.caption)
                            }
                            if let take = session.result.comparison {
                                Text("Comparison · \(take.step.title)").font(.caption.bold())
                                if let report = take.report {
                                    DisclosureGroup("Compare hum, vowels & lyrics") {
                                        ComparisonReportView(report: report, count: take.commonNotes)
                                    }.font(.caption)
                                }
                            }
                            if let lesson = session.result.lesson {
                                DisclosureGroup(lesson.skill) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(session.result.feedback)
                                        Text(lesson.exercise)
                                        Text(lesson.goal).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.font(.caption)
                            }
                        }
                        Spacer()
                        Text("Overall \(Int(session.result.overallScore))%")
                            .font(PitchLabDesign.TypeStyle.metric.monospacedDigit()).foregroundStyle(PitchLabDesign.successAction)
                        Text("\(String(format: "%.1f", session.result.averageCentsError))¢")
                            .font(PitchLabDesign.TypeStyle.technical).foregroundStyle(.secondary)
                    }
                    .padding(12).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 11))
                }
                if moreHistory { Button("Show older takes") { refreshSavedSessions(append: true) } }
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

    private func evaluate(repeating: Bool = false, completed: Bool = false) {
        let phrases = selectedPracticePhrases
        let targetNotes = phrases.flatMap(\.notes)
        guard score == nil, !feedback.isScoring, !liveContour.isEmpty, !targetNotes.isEmpty,
              let analysis, let first = phrases.first, let last = phrases.last else { return }
        let ticket = feedback.begin(repeating: repeating)
        let temporary = customLoop != nil
        let drill = comparison
        let pendingRetest = retest
        let context = keyContext
        let take = liveContour
        let pass = practicePass
        let octaves = matchOctaves
        let level = practiceLevel
        let songName = URL(fileURLWithPath: analysis.audio_path).deletingPathExtension().lastPathComponent
        let firstNumber = (analysis.phrases.firstIndex(where: { $0.id == first.id }) ?? 0) + 1
        let lastNumber = (analysis.phrases.firstIndex(where: { $0.id == last.id }) ?? 0) + 1
        let label = firstNumber == lastNumber ? "Phrase \(firstNumber)" : "Phrases \(firstNumber)–\(lastNumber)"
        Task {
            var result = await Task.detached(priority: .userInitiated) {
                PitchScorer.evaluateAttempt(userContour: take, targetNotes: targetNotes, tolerance: level,
                                            referenceContour: analysis.pitch_contour, matchOctaves: octaves,
                                            fixedWindows: temporary)
            }.value
            if temporary {
                feedback.finish(ticket, result: result)
                return
            }
            result.keyContext = context
            result.completedSelection = completed
            result.isLoopPass = repeating || pass.automaticLoop
            result.usedVocalGuide = pass.usedVocalGuide
            if let drill { result.comparison = drill.assess(result) }
            if let pendingRetest, pendingRetest.id == retest?.id {
                result.exerciseReview = pendingRetest.review(result)
            }
            // A later loop or another song may now own the feedback panel.
            let accepted = feedback.finish(ticket, result: result)
            if accepted {
                if result.exerciseReview != nil { retest = nil }
                feedbackSession = nil
            } else {
                result.exerciseReview = nil
            }
            do {
                let saved = try PracticeSessionStore().save(songName: songName, fileHash: analysis.file_hash, phraseName: label, result: result)
                if accepted {
                    keyProgress.record(result, sessionID: saved.id)
                    if completed { feedbackSession = saved }
                }
                savedSessions.insert(saved, at: 0)
                rangeRevision = UUID()
            } catch {
                if accepted && drill == nil { keyProgress = KeyProgress() }
                importErrorTitle = "Could not save practice history"
                importError = error.localizedDescription
            }
        }
    }

    private func refreshSavedSessions(append: Bool = false) {
        do {
            let page = try PracticeSessionStore().recentSessions(limit: 31, offset: append ? savedSessions.count : 0)
            moreHistory = page.count > 30
            if !append { savedSessions.removeAll() }
            savedSessions.append(contentsOf: page.prefix(30))
        } catch {
            importErrorTitle = "Could not read practice history"
            importError = error.localizedDescription
        }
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
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pitchlab-lyrics-\(UUID().uuidString).lrc")
        let lyricsInputURL = suppliedLyrics.map { _ in
            FileManager.default.temporaryDirectory.appendingPathComponent("pitchlab-lyrics-\(UUID().uuidString).txt")
        }
        defer {
            try? FileManager.default.removeItem(at: outputURL)
            if let lyricsInputURL { try? FileManager.default.removeItem(at: lyricsInputURL) }
        }
        var arguments = ["--audio", analysis.vocal_stem, "--output", outputURL.path]
        if let suppliedLyrics, let lyricsInputURL {
            try suppliedLyrics.write(to: lyricsInputURL, atomically: true, encoding: .utf8)
            arguments += ["--lyrics-input", lyricsInputURL.path]
        }
        try await LocalPythonRuntime.run("transcribe_lyrics.py", arguments: arguments)
        let lyrics = try String(contentsOf: outputURL, encoding: .utf8)
        guard !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "PitchLabLyrics", code: 1, userInfo: [NSLocalizedDescriptionKey: "No timed lyrics were detected."])
        }
        return lyrics
    }

    private func generatePhraseLesson(phrase: PracticePhrase, analysis: SongAnalysis) async throws -> PhraseTeacherLesson {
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
        return try await PhraseTeacherService.generate(evidence: data)
    }

    private func tempoLabel(_ analysis: SongAnalysis) -> String {
        guard let bpm = analysis.estimated_bpm, bpm > 0 else { return "Tempo unavailable" }
        if let alternate = analysis.alternate_bpm, alternate > 0 {
            return "\(Int(min(bpm, alternate).rounded())) / \(Int(max(bpm, alternate).rounded())) BPM"
        }
        return "\(Int(bpm.rounded())) BPM"
    }

    private func refreshSongs() {
        do { songs = try SongLibrary().entries() }
        catch { importErrorTitle = "Could not read Songs"; importError = error.localizedDescription }
    }

    private func prepareCoaching(_ plan: VocalCoachReport.Plan) {
        guard !dailyBusy, !controlledPractice, !preparingKey else { return }
        guard !matchOctaves, plan.context.tolerance == practiceLevel.rawValue else {
            importErrorTitle = "Different scoring settings"
            importError = "In Settings, turn off other-octave matching and choose ±\(Int(plan.context.tolerance))¢ for this target."
            return
        }
        openSong(plan.context.songID, coaching: plan)
    }

    private func openSong(_ id: UUID, coaching: VocalCoachReport.Plan? = nil) {
        guard !isAnalyzing, !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                let song = try await Task.detached { try SongLibrary().open(id) }.value
                await activate(song, id: id)
                if let coaching {
                    let context = coaching.context
                    guard keySteps == context.steps, song.file_hash == coaching.take.fileHash,
                          let phrase = analysis?.phrases.first(where: { $0.id == context.phrases.first }),
                          phrase.notes.sorted(by: { $0.start_time < $1.start_time }).map(\.id) == coaching.take.result.noteResults.map(\.id),
                          let mode = PracticeMode(rawValue: context.mode) else {
                        importErrorTitle = "Practice target changed"
                        importError = "Check the song and practice key before retrying this plan. No practice started."
                        return
                    }
                    practiceMode = mode
                    revealLesson()
                    repeatsPhrase = false
                    phrasesPerPractice = 1
                    playback.setRate(coaching.rate)
                    selectPhrase(phrase.id)
                }
            } catch { importErrorTitle = "Could not open song"; importError = error.localizedDescription }
        }
    }

    private func savePosition(_ id: UUID, phrase: Int) {
        do {
            let entry = try SongLibrary().bookmark(id, phrase: phrase)
            songs.removeAll { $0.id == id }
            songs.insert(entry, at: 0)
        } catch {
            importErrorTitle = "Could not save practice position"
            importError = error.localizedDescription
        }
    }

    private func activate(_ original: SongAnalysis, id: UUID) async {
        let stored = UserDefaults.standard.array(forKey: "pitchlab.keys.\(id.uuidString)") as? [Int] ?? []
        let keys = stored.count == 2 && stored.allSatisfy({ PracticeKey.offsets.contains($0) }) ? stored : [0, 0]
        var result = original
        var files: PracticeKeyRender?
        preparingKey = keys[0] != 0
        defer { preparingKey = false }
        do {
            (result, files) = try await PracticeKeyRender.prepare(original: original, steps: keys[0])
        } catch {
            importErrorTitle = "Saved key unavailable — opened in original key"
            importError = error.localizedDescription
        }
        endComparison()
        stopPitchCapture()
        playback.stop()
        exitLoop()
        waveTools = WaveformTools()
        diagnostics.reset()
        clearTake()
        originalSong = original
        keySteps = files == nil ? 0 : keys[0]
        goalSteps = keys[1]
        keyProgress = KeyProgress()
        headphonesConfirmed = false
        practiceMode = .listen
        if phrasesPerPractice == Self.wholeSong { phrasesPerPractice = 1 }
        if result.separation_mode == "isolated_vocal" { vocalsEnabled = true }
        analysis = result
        analysisRevision = UUID()
        songDifficulty = SongDifficulty(notes: result.notes)
        lyricsText = UserDefaults.standard.string(forKey: "lyrics.\(result.file_hash)") ?? ""
        activeSongID = id
        let number = songs.first(where: { $0.id == id })?.lastPhrase ?? 1
        let index = min(max(0, number - 1), max(0, result.phrases.count - 1))
        playback.load(url: URL(fileURLWithPath: result.original_mix_path ?? result.vocal_stem))
        keyRender = files
        if !result.phrases.isEmpty { selectPhrase(result.phrases[index].id) }
        selection = .practice
    }

    private func importSong() {
        guard exercise == nil, !showPerformance, !isAnalyzing, !isPreparingPlayback else { return }
        importErrorTitle = "Couldn’t import audio"
        let panel = NSOpenPanel()
        panel.title = "Choose audio for practice"
        panel.allowedContentTypes = ["mp3", "wav", "flac", "m4a", "aac", "aiff", "aif", "caf", "ogg"].compactMap { UTType(filenameExtension: $0) }
        let isolated = NSButton(checkboxWithTitle: "Isolated vocal (no instruments, no separation model needed)", target: nil, action: nil)
        isolated.sizeToFit()
        panel.accessoryView = isolated
        panel.isAccessoryViewDisclosed = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        analysisStage = "prepare"
        analysisMessage = "Opening audio and checking its format"
        separationProgress = nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { isAnalyzing = true }
        let vocalOnly = isolated.state == .on
        let limit = profile.isCalibrated ? min(12, max(0.75, profile.breath.mptSeconds * 0.75)) : 12
        Task {
            defer { isAnalyzing = false }
            do {
                let id = UUID()
                let result = try await SongLibrary().importSong(from: url, isolated: vocalOnly, phraseLimit: limit, id: id) { data in
                    guard let event = try? JSONDecoder().decode(AnalysisProgressEvent.self, from: data) else { return }
                    Task { @MainActor in
                        analysisStage = event.stage
                        analysisMessage = event.message
                        separationProgress = event.stage == "separation" ? event.percent.map { Double($0) / 100 } : nil
                    }
                }
                refreshSongs()
                await activate(result, id: id)
            } catch { importError = error.localizedDescription }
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
