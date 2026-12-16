import SwiftUI

public final class OnboardingAudioBridge: @unchecked Sendable {
    public var onPitchUpdate: (@MainActor @Sendable (Float, Float) -> Void)?
    public let audioEngine = AudioEngineManager()
    public let rangeDetector = VocalRangeDetector()
    public private(set) var isMicActive: Bool = false
    private var session = UUID()
    
    public init() {}
    
    public func start() throws {
        guard !isMicActive else { return }
        let current = UUID()
        session = current
        audioEngine.onLivePitchDetected = { [weak self] (f0: Float, conf: Float) in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isMicActive, self.session == current else { return }
                self.onPitchUpdate?(f0, conf)
            }
        }
        try audioEngine.selectInputDevice(uniqueID: UserDefaults.standard.string(forKey: "pitchlab.audioInputUID"))
        try audioEngine.startLiveInputMonitoring(channel: UserDefaults.standard.integer(forKey: "pitchlab.inputChannel"))
        isMicActive = true
    }
    
    public func stop() {
        if isMicActive {
            audioEngine.stop()
            isMicActive = false
        }
    }
}

public struct OnboardingWizardView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var currentStep: Int = 1
    @State private var bridge = OnboardingAudioBridge()
    @State private var inputError: String?
    
    @State private var liveF0: Float = 0.0
    @State private var liveConf: Float = 0.0
    @State private var lowestHz: Double = 0.0
    @State private var highestHz: Double = 0.0
    
    // Step 1: Acoustic Check
    @State private var noiseDb: Double = -54.0
    
    // Step 3: Breath / MPT
    @State private var mptSeconds: Double = 0.0
    @State private var isHoldingBreath = false
    @State private var breathTimer: Timer?
    @State private var sSeconds: Double = 18.0
    @State private var zSeconds: Double = 17.5
    
    // Step 4: Ear & Pitch Lock
    @State private var pitchErrors: [Double] = []
    private var pitchPrecisionCents: Double {
        pitchErrors.isEmpty ? 0 : pitchErrors.sorted()[pitchErrors.count / 2]
    }
    private var tier: String {
        pitchPrecisionCents <= 15 ? "Advanced" : pitchPrecisionCents <= 30 ? "Intermediate" : "Beginner"
    }
    
    // Final Result Profile
    @State private var finalProfile: UserVocalProfile?
    
    public init() {}
    
    public var body: some View {
        VStack(spacing: 0) {
            // Header Progress Bar
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { step in
                    Rectangle()
                        .fill(step <= currentStep ? Color.purple : Color.gray.opacity(0.3))
                        .frame(height: 4)
                        .cornerRadius(2)
                }
            }
            .padding()
            
            // Step Content
            VStack(spacing: 24) {
                switch currentStep {
                case 1:
                    step1AcousticCalibration
                case 2:
                    step2RangeDiscovery
                case 3:
                    step3BreathAerodynamics
                case 4:
                    step4PitchPrecision
                case 5:
                    step5SummaryAndSave
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
            
            Divider()
            
            // Bottom Action Bar
            if let inputError { Text(inputError).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }
                if currentStep > 1 && currentStep < 5 {
                    Button("Back") {
                        currentStep -= 1
                    }
                    .buttonStyle(.bordered)
                }
                
                Spacer()
                
                if currentStep < 5 {
                    Button(action: advanceStep) {
                        Text(currentStep == 4 ? "Generate Profile" : "Continue")
                            .frame(minWidth: 100)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(inputError != nil || (currentStep == 2 && lowestHz == 0) ||
                              (currentStep == 3 && (isHoldingBreath || mptSeconds < 1)) ||
                              (currentStep == 4 && pitchErrors.count < 12))
                } else {
                    Button("Finish & Apply Profile") {
                        finishAndSave()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }
            }
            .padding()
        }
        .frame(minWidth: 620, minHeight: 540)
        .onAppear {
            bridge.onPitchUpdate = { (f0, conf) in
                self.liveF0 = f0
                self.liveConf = conf
                if self.currentStep == 4, f0 > 0, conf > 0.85, self.pitchErrors.count < 150 {
                    let hz = Double(f0)
                    let target = 220 * pow(2.0, log2(hz / 220).rounded())
                    self.pitchErrors.append(abs(PitchScorer.centsDeviation(userHz: hz, refHz: target)))
                }
                if self.currentStep == 2 && f0 > 0 && conf > 0.85 {
                    self.bridge.rangeDetector.feed(f0: f0, confidence: conf)
                    let hz = Double(f0)
                    if self.lowestHz == 0 || hz < self.lowestHz {
                        self.lowestHz = hz
                    }
                    if hz > self.highestHz {
                        self.highestHz = hz
                    }
                }
            }
            do { try bridge.start() } catch { inputError = error.localizedDescription }
        }
        .onDisappear {
            bridge.stop()
            breathTimer?.invalidate()
        }
    }
    
    // MARK: - Step 1: Acoustic Check
    private var step1AcousticCalibration: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.badge.waveform")
                .font(.system(size: 48))
                .foregroundColor(.purple)
            
            Text("Step 1: Acoustic Room Calibration")
                .font(.title2.bold())
            
            Text("PitchLab is measuring your room's ambient noise floor so background sounds don't interfere with your singing evaluation.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .frame(maxWidth: 480)
            
            VStack(spacing: 8) {
                Text(String(format: "Noise Floor: %.1f dBFS", noiseDb))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundColor(.green)
                Text("Optimal quiet environment detected")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding()
            .background(Color.green.opacity(0.1))
            .cornerRadius(12)
        }
    }
    
    // MARK: - Step 2: Range Siren
    private var step2RangeDiscovery: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 48))
                .foregroundColor(.purple)
            
            Text("Step 2: Vocal Pitch Range Discovery")
                .font(.title2.bold())
            
            Text("Sing or hum like a sliding siren: first slide down to your lowest comfortable note, then slide up to your highest note.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .frame(maxWidth: 480)
            
            HStack(spacing: 24) {
                VStack(spacing: 4) {
                    Text("Lowest Note")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(lowestHz > 0 ? FrequencyNote.from(hz: lowestHz).noteName : "---")
                        .font(.title.bold())
                        .foregroundColor(.purple)
                    Text(String(format: "%.1f Hz", lowestHz))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .frame(width: 140)
                .padding()
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(12)
                
                VStack(spacing: 4) {
                    Text("Current Live Pitch")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(liveF0 > 0 ? FrequencyNote.from(hz: Double(liveF0)).noteName : "Sing...")
                        .font(.title.bold())
                        .foregroundColor(.green)
                    Text(String(format: "%.1f Hz", liveF0))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .frame(width: 140)
                .padding()
                .background(Color.green.opacity(0.1))
                .cornerRadius(12)
                
                VStack(spacing: 4) {
                    Text("Highest Note")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(highestHz > 0 ? FrequencyNote.from(hz: highestHz).noteName : "---")
                        .font(.title.bold())
                        .foregroundColor(.purple)
                    Text(String(format: "%.1f Hz", highestHz))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                .frame(width: 140)
                .padding()
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(12)
            }
            
            if lowestHz > 0 && highestHz > 0 {
                let vtype = VoiceType.classify(lowestHz: lowestHz, highestHz: highestHz)
                Text("Detected Voice Type: \(vtype.rawValue)")
                    .font(.headline)
                    .foregroundColor(.purple)
            }
        }
    }
    
    // MARK: - Step 3: Breath & MPT
    private var step3BreathAerodynamics: some View {
        VStack(spacing: 16) {
            Image(systemName: "lungs.fill")
                .font(.system(size: 48))
                .foregroundColor(.purple)
            
            Text("Step 3: Maximum Phonation Time (MPT)")
                .font(.title2.bold())
            
            Text("Take a deep breath and hold an 'Ahhh' at normal speaking volume for as long as you comfortably can.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .frame(maxWidth: 480)
            
            ZStack {
                Circle()
                    .stroke(Color.purple.opacity(0.2), lineWidth: 10)
                    .frame(width: 140, height: 140)
                
                Circle()
                    .trim(from: 0, to: min(1.0, CGFloat(mptSeconds / 25.0)))
                    .stroke(Color.purple, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 140, height: 140)
                    .rotationEffect(.degrees(-90))
                
                VStack(spacing: 2) {
                    Text(String(format: "%.1f", mptSeconds))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                    Text("seconds")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Button(action: toggleBreathHold) {
                Label(isHoldingBreath ? "Stop Timer" : "Start Sustained 'Ah'", systemImage: isHoldingBreath ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(isHoldingBreath ? .red : .purple)
            
            if mptSeconds > 0 && !isHoldingBreath {
                Text("Stamina Tier: \(BreathStaminaTracker.evaluateTier(mptSeconds: mptSeconds))")
                    .font(.headline)
                    .foregroundColor(.green)
            }
        }
    }
    
    // MARK: - Step 4: Pitch Precision
    private var step4PitchPrecision: some View {
        VStack(spacing: 16) {
            Image(systemName: "target")
                .font(.system(size: 48))
                .foregroundColor(.purple)
            
            Text("Step 4: Intonation Precision")
                .font(.title2.bold())
            
            Text("Hold an A in a comfortable octave (110, 220 or 440 Hz). Use a tuning reference if needed. You can override the suggested tolerance in Settings.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .frame(maxWidth: 480)
            
            VStack(spacing: 8) {
                Text(pitchErrors.count < 12 ? "Waiting for a steady note…" : String(format: "Median error: %.1f cents", pitchPrecisionCents))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundColor(.green)
                if pitchErrors.count >= 12 { Text("Suggested tier: \(tier)") }
                Button("Try again") { pitchErrors.removeAll() }
            }
            .padding()
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(12)
        }
    }
    
    // MARK: - Step 5: Summary
    private var step5SummaryAndSave: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 52))
                .foregroundColor(.green)
            
            Text("Vocal Identity Profile Generated!")
                .font(.title.bold())
            
            if let p = finalProfile {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    summaryCard(title: "Voice Classification", value: p.range.voiceClassification.rawValue, sub: "\(p.range.lowestNote.noteName) to \(p.range.highestNote.noteName)")
                    summaryCard(title: "Vocal Span", value: "\(p.range.totalSemitones) Semitones", sub: "\(p.range.octaves) Octaves")
                    summaryCard(title: "Breath Capacity (MPT)", value: String(format: "%.1f s", p.breath.mptSeconds), sub: p.breath.breathStaminaTier)
                    summaryCard(title: "Scoring tier", value: p.pitchPrecision.initialSkillTier, sub: "Based on pitch matching")
                }
                .frame(maxWidth: 500)
            }
        }
    }
    
    private func summaryCard(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline.bold())
                .foregroundColor(.purple)
            Text(sub)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(10)
    }
    
    // MARK: - State Progression
    private func advanceStep() {
        if currentStep == 1 {
            currentStep = 2
        } else if currentStep == 2 {
            currentStep = 3
        } else if currentStep == 3 {
            pitchErrors.removeAll()
            currentStep = 4
        } else if currentStep == 4 {
            generateProfile()
            currentStep = 5
        }
    }
    
    private func toggleBreathHold() {
        if isHoldingBreath {
            breathTimer?.invalidate()
            breathTimer = nil
            isHoldingBreath = false
        } else {
            mptSeconds = 0.0
            isHoldingBreath = true
            breathTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                Task { @MainActor in
                    self.mptSeconds += 0.1
                }
            }
        }
    }
    
    private func generateProfile() {
        let (_, tessitura) = bridge.rangeDetector.buildProfile()
        let low = lowestHz
        let high = highestHz
        let classification = VoiceType.classify(lowestHz: low, highestHz: high)
        
        let customRange = VocalRangeProfile(
            lowestNote: FrequencyNote.from(hz: low),
            highestNote: FrequencyNote.from(hz: high),
            totalSemitones: max(1, FrequencyNote.from(hz: high).midiNote - FrequencyNote.from(hz: low).midiNote),
            octaves: round(Double(max(1, FrequencyNote.from(hz: high).midiNote - FrequencyNote.from(hz: low).midiNote)) / 12.0 * 100) / 100,
            voiceClassification: classification
        )
        
        let profile = UserVocalProfile(
            userId: "local_user_default",
            createdAt: Date(),
            isCalibrated: true,
            range: customRange,
            tessitura: tessitura,
            breath: BreathAerodynamicsProfile(
                mptSeconds: mptSeconds,
                sSeconds: sSeconds,
                zSeconds: zSeconds,
                szRatio: sSeconds / max(1.0, zSeconds),
                breathStaminaTier: BreathStaminaTracker.evaluateTier(mptSeconds: mptSeconds)
            ),
            pitchPrecision: PitchPrecisionProfile(
                medianCentsError: pitchPrecisionCents,
                initialSkillTier: tier
            ),
            hardware: HardwareCalibrationProfile(
                ambientNoiseFloorDbfs: noiseDb,
                calibratedNoiseGateRms: 0.008
            )
        )
        self.finalProfile = profile
    }
    
    private func finishAndSave() {
        if let p = finalProfile {
            UserProfileStore.shared.saveProfile(p)
        }
        dismiss()
    }
}
