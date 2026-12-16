import Foundation

/// Single tap producer, single serial consumer. A slot is not returned to the
/// producer until the consumer has finished reading it. No borrowed tap memory
/// survives the callback. There is no blocking wait or per-block dispatch closure.
final class PitchInputQueue: @unchecked Sendable {
    typealias Analyze = @Sendable (UnsafePointer<Float>, Int, Double, Bool) -> Void
    private final class Slot {
        let samples: UnsafeMutablePointer<Float>
        var frames = 0
        var start = 0.0
        var submitted: UInt64 = 0
        var gap = false
        init(_ capacity: Int) { samples = .allocate(capacity: capacity) }
        deinit { samples.deallocate() }
    }

    private let queue = DispatchQueue(label: "PitchLab.livePitch", qos: .userInteractive)
    private let wake: DispatchSourceUserDataAdd
    private let rejections: DispatchSourceUserDataAdd
    private var dropped = 0
    private var queueWait = TimingWindow()
    private let free: DispatchSemaphore
    private let ready = DispatchSemaphore(value: 0)
    private let slots: [Slot]
    private let capacity: Int
    private let analyze: Analyze
    private var write = 0  // producer only
    private var gap = false
    private var read = 0   // consumer only

    init(capacity: Int, depth: Int = 8, analyze: @escaping Analyze) {
        precondition(depth > 0 && capacity > 0)
        self.capacity = capacity
        self.analyze = analyze
        slots = (0..<depth).map { _ in Slot(capacity) }
        free = DispatchSemaphore(value: depth)
        wake = DispatchSource.makeUserDataAddSource(queue: queue)
        rejections = DispatchSource.makeUserDataAddSource(queue: queue)
        rejections.setEventHandler { [weak self] in
            guard let self else { return }
            dropped += Int(rejections.data)
        }
        rejections.resume()
        wake.setEventHandler { [weak self] in self?.drain() }
        wake.resume()
    }

    deinit {
        wake.cancel()
        rejections.cancel()
        // On cancellation, return unused reservations without delivering old samples.
        while ready.wait(timeout: .now()) == .success { free.signal() }
    }

    static func live(sampleRate: Double, roomUntil: Double,
                     detected: (@Sendable (Float, Float) -> Void)?,
                     timestamped: (@Sendable (Float, Float, Double) -> Void)?,
                     exercise: (@Sendable (Float, Float, Double, Float) -> Void)?) -> PitchInputQueue {
        let tracker = RealtimePitchTracker(sampleRate: Float(sampleRate), bufferSize: max(2048, Int(sampleRate * 0.04)))
        let gate = LiveVoiceGate(roomUntil: roomUntil)
        let dense = timestamped != nil || exercise != nil
        return PitchInputQueue(capacity: max(8192, Int(sampleRate * 0.25))) { samples, frames, start, gap in
            if gap { tracker.reset(); gate.reset() }
            var offset = 0
            while offset < frames {
                let count = dense ? min(frames - offset, tracker.framesUntilAnalysis) : frames
                let (hz, confidence) = tracker.process(samples: samples.advanced(by: offset), count: count)
                offset += count
                if offset == frames { detected?(hz, confidence) }
                guard dense, tracker.didAnalyzeWindow else { continue }
                let center = PracticeCaptureTiming.windowCenter(bufferStart: start, callback: start,
                    frames: offset, window: tracker.bufferSize, sampleRate: sampleRate)
                gate.observe(.init(hz: hz, confidence: confidence, time: center, power: tracker.windowPower)) { sample in
                    timestamped?(sample.hz, sample.confidence, sample.time)
                    exercise?(sample.hz, sample.confidence, sample.time, sample.power)
                }
            }
        }
    }

    @discardableResult
    func submit(_ input: UnsafePointer<Float>, frames: Int, start: Double) -> Bool {
        guard frames > 0, frames <= capacity, start.isFinite, free.wait(timeout: .now()) == .success else {
            gap = true
            rejections.add(data: 1)
            return false
        }
        let slot = slots[write]
        slot.samples.update(from: input, count: frames)
        slot.frames = frames
        slot.start = start
        slot.submitted = DispatchTime.now().uptimeNanoseconds
        slot.gap = gap
        gap = false
        write = (write + 1) % slots.count
        ready.signal()
        wake.add(data: 1)
        return true
    }

    private func drain() {
        // Limit each turn so a flush barrier is not starved by a busy producer.
        for _ in slots.indices {
            guard ready.wait(timeout: .now()) == .success else { return }
            let slot = slots[read]
            queueWait.record(Double(DispatchTime.now().uptimeNanoseconds - slot.submitted) / 1e9)
            analyze(UnsafePointer(slot.samples), slot.frames, slot.start, slot.gap)
            read = (read + 1) % slots.count
            free.signal()
        }
    }

    /// Read consumer-owned counters without locking the tap or sorting on the DSP queue.
    func statistics() async -> (wait: TimingWindow, dropped: Int) {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: (queueWait, dropped)) }
        }
    }

    /// Final scoring must wait for both accepted PCM and the main-queue sample
    /// callbacks emitted from it. Never block the main thread waiting for DSP.
    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                drain()
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }
}