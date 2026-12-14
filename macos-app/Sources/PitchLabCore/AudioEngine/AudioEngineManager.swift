import Foundation
import AVFoundation
import AudioToolbox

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
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var pitchTracker = RealtimePitchTracker()
    private var captureEngine: AVAudioEngine?
    private var metronomeEngine: AVAudioEngine?
    private var metronomePlayer: AVAudioPlayerNode?
    private var metronomeOutputUID: String?
    private var captureInputUID: String?
    
    /// Compatibility callback used by existing pitch consumers.
    public var onLivePitchDetected: (@Sendable (Float, Float) -> Void)?
    /// Timestamped callback for timeline rendering and capture-aligned contours.
    public var onLivePitchSampleDetected: (@Sendable (Float, Float, Double) -> Void)?
    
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
    
    public func startLiveInputMonitoring() throws {
        guard !isCaptureRunning else { return }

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
        if abs(Double(pitchTracker.sampleRate) - inputFormat.sampleRate) > 1 {
            pitchTracker = RealtimePitchTracker(sampleRate: Float(inputFormat.sampleRate), bufferSize: pitchTracker.bufferSize)
        }
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, time in
            guard let self = self, let channelData = buffer.floatChannelData else { return }
            let frameLength = Int(buffer.frameLength)
            let (f0, conf) = self.pitchTracker.process(samples: channelData[0], count: frameLength)
            // The YIN estimate describes the center of the rolling analysis window,
            // which can begin in a previous tap buffer when input chunks are small.
            let windowCenterOffset = (Double(frameLength) - Double(self.pitchTracker.bufferSize) / 2) / inputFormat.sampleRate
            let sampleHostTime = time.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: time.hostTime) + windowCenterOffset
                : ProcessInfo.processInfo.systemUptime + windowCenterOffset
            self.onLivePitchDetected?(f0, conf)
            self.onLivePitchSampleDetected?(f0, conf, sampleHostTime)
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
