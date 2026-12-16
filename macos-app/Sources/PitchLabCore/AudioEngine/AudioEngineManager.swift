import Foundation
import AVFoundation
import AudioToolbox
import Accelerate

/// Converts the song's media clock into upcoming metronome beat events.
public struct MetronomeBeatClock: Sendable {
    public let bpm: Double
    public let beatOffset: Double
    public private(set) var nextBeatIndex: Int
    private var lastMediaTime: Double?

    public init(bpm: Double, beatOffset: Double = 0, startingAt mediaTime: Double) {
        self.bpm = bpm
        self.beatOffset = max(0, beatOffset)
        self.nextBeatIndex = bpm > 0 ? Int(floor((mediaTime - self.beatOffset) * bpm / 60)) + 1 : 0
        self.lastMediaTime = mediaTime
    }

    public mutating func reset(startingAt mediaTime: Double) {
        nextBeatIndex = bpm > 0 ? Int(floor((mediaTime - beatOffset) * bpm / 60)) + 1 : 0
        lastMediaTime = mediaTime
    }

    /// Returns a scheduled beat once it is within a short host-clock lookahead.
    public mutating func nextTick(mediaTime: Double, playbackRate: Double, lookahead: Double = 0.08) -> (beatIndex: Int, delay: Double)? {
        guard bpm.isFinite, bpm > 0, mediaTime.isFinite, playbackRate.isFinite, playbackRate > 0 else { return nil }
        let beatDuration = 60 / bpm
        if let lastMediaTime, mediaTime < lastMediaTime - 0.05 {
            reset(startingAt: mediaTime)
        }
        lastMediaTime = mediaTime
        let beatTime = beatOffset + Double(nextBeatIndex) * beatDuration
        let remainingMediaTime = beatTime - mediaTime
        if remainingMediaTime < -beatDuration * 0.5 {
            nextBeatIndex = Int(floor((mediaTime - beatOffset) / beatDuration)) + 1
            return nil
        }
        guard remainingMediaTime <= playbackRate * lookahead else { return nil }
        let beat = nextBeatIndex
        nextBeatIndex += 1
        return (beat, max(0, remainingMediaTime / playbackRate))
    }
}

public final class AudioEngineManager: NSObject, @unchecked Sendable {
    /// Allow the input device to start, then measure the room before playback.
    /// Exercises already have a longer silent count-in.
    public static let roomToneSeconds = 0.4
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var captureEngine: AVAudioEngine?
    private var metronomeEngine: AVAudioEngine?
    private var metronomePlayer: AVAudioPlayerNode?
    private var metronomeOutputUID: String?
    private var captureInputUID: String?
    
    /// Compatibility callback used by existing pitch consumers.
    public var onLivePitchDetected: (@Sendable (Float, Float) -> Void)?
    /// Timestamped callback for timeline rendering and capture-aligned contours.
    public var onLivePitchSampleDetected: (@Sendable (Float, Float, Double) -> Void)?
    /// Same calibrated time source, with the power of the tracker's pitch window.
    public var onExerciseSample: (@Sendable (Float, Float, Double, Float) -> Void)?
    
    private var isCaptureRunning = false
    
    public override init() {
        super.init()
    }
    
    private func setupEngine() -> (AVAudioEngine, AVAudioPlayerNode) {
        if let engine, let playerNode { return (engine, playerNode) }
        let engine = AVAudioEngine()
        let playerNode = AVAudioPlayerNode()
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: nil)
        self.engine = engine
        self.playerNode = playerNode
        return (engine, playerNode)
    }

    private func setupMetronomeEngine() throws -> (AVAudioEngine, AVAudioPlayerNode) {
        if let metronomeEngine, let metronomePlayer { return (metronomeEngine, metronomePlayer) }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: nil)
        if let metronomeOutputUID, !metronomeOutputUID.isEmpty {
            try applyMetronomeOutput(uniqueID: metronomeOutputUID, engine: engine)
        }
        engine.prepare()
        self.metronomeEngine = engine
        self.metronomePlayer = player
        return (engine, player)
    }

    private func applyMetronomeOutput(uniqueID: String, engine: AVAudioEngine) throws {
        guard let deviceID = AudioDeviceManager.deviceID(forUniqueID: uniqueID),
              let audioUnit = engine.outputNode.audioUnit else {
            throw NSError(domain: "PitchLabMetronome", code: 1, userInfo: [NSLocalizedDescriptionKey: "That playback device is no longer available."])
        }
        var selectedDeviceID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &selectedDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw NSError(domain: "PitchLabMetronome", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not route metronome clicks to that playback device (Core Audio error \(status))."])
        }
    }

    private func makeCaptureEngine() throws -> AVAudioEngine {
        let captureEngine = AVAudioEngine()
        if let captureInputUID, !captureInputUID.isEmpty {
            guard let deviceID = AudioDeviceManager.deviceID(forUniqueID: captureInputUID),
                  let audioUnit = captureEngine.inputNode.audioUnit else {
                throw NSError(domain: "PitchLabAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "That microphone is no longer available. Choose another input in Settings."])
            }
            var selectedDeviceID = deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &selectedDeviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            guard status == noErr else {
                throw NSError(domain: "PitchLabAudio", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not select that microphone (Core Audio error \(status)). Choose System default or another input in Settings."])
            }
        }
        return captureEngine
    }

    /// Route click audio to the same output device selected for song playback.
    public func selectMetronomeOutputDevice(uniqueID: String?) throws {
        metronomeOutputUID = uniqueID
        guard let uniqueID, !uniqueID.isEmpty else {
            metronomePlayer?.stop()
            metronomeEngine?.stop()
            metronomePlayer = nil
            metronomeEngine = nil
            return
        }
        guard AudioDeviceManager.deviceID(forUniqueID: uniqueID) != nil else {
            throw NSError(domain: "PitchLabMetronome", code: 1, userInfo: [NSLocalizedDescriptionKey: "That playback device is no longer available."])
        }
        metronomePlayer?.stop()
        metronomeEngine?.stop()
        metronomePlayer = nil
        metronomeEngine = nil
    }

    public func startMetronome() throws {
        let (engine, player) = try setupMetronomeEngine()
        guard !engine.isRunning else { return }
        try engine.start()
        player.play()
    }

    public func stopMetronome() {
        metronomePlayer?.stop()
        metronomeEngine?.stop()
    }

    /// Reuse the selected click output for a listen-only exercise. The entire
    /// pattern is scheduled as one buffer, not triggered by UI refreshes.
    public func previewExercise(_ exercise: CorrectiveExercise) throws -> Double {
        try previewTones(render: exercise.reference)
    }

    public func previewTones(render: (Double) -> [Float]) throws -> Double {
        let (engine, player) = try setupMetronomeEngine()
        player.stop()
        let format = player.outputFormat(forBus: 0)
        let samples = render(format.sampleRate)
        guard !samples.isEmpty, !format.isInterleaved, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channels = buffer.floatChannelData else {
            throw NSError(domain: "PitchLabAudio", code: 3, userInfo: [NSLocalizedDescriptionKey: "Check your playback device and sample rate in Audio MIDI Setup."])
        }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for i in 0..<Int(format.channelCount) { channels[i].update(from: base, count: source.count) }
        }
        if !engine.isRunning { try engine.start() }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        let start = ProcessInfo.processInfo.systemUptime + 0.08
        player.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start)))
        return start
    }

    /// Schedule a short synthesized click on the audio host clock.
    public func scheduleMetronomeClick(atHostTime hostTime: UInt64, accented: Bool) {
        guard let metronomeEngine, let metronomePlayer, metronomeEngine.isRunning else { return }
        let outputFormat = metronomeEngine.outputNode.outputFormat(forBus: 0)
        guard outputFormat.sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: outputFormat.sampleRate, channels: 1) else { return }
        let frameCount = AVAudioFrameCount(outputFormat.sampleRate * 0.055)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frameCount
        let frequency = accented ? 1760.0 : 1320.0
        for frame in 0..<Int(frameCount) {
            let time = Double(frame) / outputFormat.sampleRate
            let envelope = exp(-time * (accented ? 72 : 86))
            channel[frame] = Float(sin(2 * Double.pi * frequency * time) * envelope * 0.55)
        }
        metronomePlayer.scheduleBuffer(buffer, at: AVAudioTime(hostTime: hostTime), options: [], completionHandler: nil)
    }
    
    /// Channel zero selects the strongest signal. Explicit channels are one-based.
    public func startLiveInputMonitoring(channel: Int = 0, recording: PerformanceCapture? = nil) throws {
        guard !isCaptureRunning else {
            if recording != nil { throw PerformanceError.interrupted }
            return
        }

        let captureEngine: AVAudioEngine
        if let existing = self.captureEngine {
            captureEngine = existing
        } else {
            captureEngine = try makeCaptureEngine()
            self.captureEngine = captureEngine
        }
        let inputNode = captureEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "PitchLabAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "PitchLab cannot read audio from the selected microphone. Choose another input in Settings."])
        }
        guard (0...Int(inputFormat.channelCount)).contains(channel), !inputFormat.isInterleaved,
              inputFormat.commonFormat == .pcmFormatFloat32 else {
            throw NSError(domain: "PitchLabAudio", code: 2, userInfo: [NSLocalizedDescriptionKey: "Check your input format and channel in Settings. This device has \(inputFormat.channelCount) channel(s)."])
        }
        // A tap owns its tracker and callback snapshots for its entire lifetime.
        let sampleRate = inputFormat.sampleRate
        try recording?.prepare(sampleRate: sampleRate)
        let tracker = RealtimePitchTracker(sampleRate: Float(sampleRate), bufferSize: max(2048, Int(sampleRate * 0.04)))
        let detected = onLivePitchDetected
        let timestamped = onLivePitchSampleDetected
        let exercise = onExerciseSample
        let dense = timestamped != nil || exercise != nil
        let gate = LiveVoiceGate(roomUntil: ProcessInfo.processInfo.systemUptime + Self.roomToneSeconds)
        inputNode.installTap(onBus: 0, bufferSize: dense ? 1024 : 2048, format: inputFormat) { buffer, time in
            guard let channelData = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            let callback = ProcessInfo.processInfo.systemUptime
            let frameLength = Int(buffer.frameLength)
            let index = channel > 0 ? channel - 1 : Self.strongestChannel(channelData, count: Int(buffer.format.channelCount), frames: frameLength)
            let start = time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : nil
            recording?.append(channelData[index], frames: frameLength,
                              host: start ?? callback - Double(frameLength) / sampleRate)
            let lastCenter = PracticeCaptureTiming.windowCenter(bufferStart: start, callback: callback,
                frames: frameLength, window: tracker.bufferSize, sampleRate: sampleRate)
            // Core Audio can supply a larger tap than requested. Keep the practice
            // contour dense without changing the onboarding callback cadence.
            let chunk = dense ? tracker.bufferSize / 2 : frameLength
            for offset in stride(from: 0, to: frameLength, by: chunk) {
                let count = min(chunk, frameLength - offset)
                let (f0, conf) = tracker.process(samples: channelData[index].advanced(by: offset), count: count)
                let remaining = frameLength - offset - count
                if remaining == 0 { detected?(f0, conf) }
                guard dense, tracker.didAnalyzeWindow else { continue }
                let center = lastCenter - Double(remaining) / sampleRate
                gate.observe(.init(hz: f0, confidence: conf, time: center, power: tracker.windowPower)) { sample in
                    timestamped?(sample.hz, sample.confidence, sample.time)
                    exercise?(sample.hz, sample.confidence, sample.time, sample.power)
                }
            }
        }
        
        do {
            captureEngine.prepare()
            try captureEngine.start()
            isCaptureRunning = true
        } catch {
            inputNode.removeTap(onBus: 0)
            captureEngine.stop()
            let code = (error as NSError).code
            throw NSError(
                domain: "PitchLabAudio",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "PitchLab could not start the selected microphone. Check Microphone access in System Settings and choose an available input device in PitchLab Settings. (Core Audio \(code))"]
            )
        }
    }

    static func strongestChannel(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) -> Int {
        guard count > 1 else { return 0 }
        var best = 0
        var peak: Float = 0
        for index in 0..<count {
            var energy: Float = 0
            vDSP_svesq(data[index], 1, &energy, vDSP_Length(frames))
            if energy > peak { best = index; peak = energy }
        }
        return best
    }

    public func selectInputDevice(uniqueID: String?) throws {
        stop()
        captureEngine = nil
        guard let uniqueID, !uniqueID.isEmpty else {
            captureInputUID = nil
            return
        }
        guard let descriptor = AudioDeviceManager.devices().first(where: { $0.id == uniqueID }), descriptor.hasInput,
              AudioDeviceManager.deviceID(forUniqueID: uniqueID) != nil else {
            throw NSError(domain: "PitchLabAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "That microphone is no longer available. Choose another input in Settings."])
        }
        captureInputUID = uniqueID
    }
    
    public func stop() {
        if isCaptureRunning, let captureEngine {
            captureEngine.inputNode.removeTap(onBus: 0)
            captureEngine.stop()
            isCaptureRunning = false
        }
    }
    
    public func playAudioFile(url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        let (engine, playerNode) = setupEngine()
        playerNode.stop()
        playerNode.scheduleFile(file, at: nil)
        if !engine.isRunning {
            try engine.start()
        }
        playerNode.play()
    }
}
