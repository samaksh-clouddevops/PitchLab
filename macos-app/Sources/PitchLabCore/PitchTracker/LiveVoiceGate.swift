import Foundation

/// Owned by a single input tap. Confirm an onset before publishing it, but
/// preserve the actual samples: no quantization, smoothing or timing shift.
final class LiveVoiceGate: @unchecked Sendable {
    struct Frame {
        let hz: Float
        let confidence: Float
        let time: Double
        let power: Float
    }

    private let roomUntil: Double
    private var room = [Float]()
    private var pending = [Frame]()
    private var last: Frame?
    private var open = false

    init(roomUntil: Double) {
        self.roomUntil = roomUntil
        room.reserveCapacity(48)
        pending.reserveCapacity(8)
    }

    func observe(_ frame: Frame, emit: (Frame) -> Void) {
        guard frame.time.isFinite, frame.power.isFinite, frame.power >= 0 else {
            reset()
            return
        }
        if frame.time < roomUntil {
            // Bounded, preallocated median: one click shouldn't set the noise floor.
            if room.count < 48 {
                let index = room.firstIndex { $0 > frame.power } ?? room.count
                room.insert(frame.power, at: index)
            }
            return
        }
        guard frame.hz.isFinite, frame.hz > 0, frame.confidence.isFinite else {
            reset()
            return
        }
        if let last {
            guard frame.time > last.time else { return }
            let ratio = max(frame.hz, last.hz) / min(frame.hz, last.hz)
            // Confirm a new pitch after a gap or a large jump, including octaves.
            if frame.time - last.time > 0.05 || ratio > 1.09 { reset() }
        }
        // Power ratios of 6.3 and 3.16 correspond to +8 and +5 dB. Relax
        // slightly once singing is established so quiet releases are retained.
        let noise = room.isEmpty ? 0 : room[room.count / 2]
        let threshold = open ? max(0.0025 * 0.0025, noise * 3.16) : max(0.003 * 0.003, noise * 6.3)
        guard frame.power >= threshold, frame.confidence >= (open ? 0.72 : 0.85) else {
            reset()
            return
        }
        last = frame
        if open {
            emit(frame)
            return
        }
        if pending.count == 8 { pending.removeFirst() }
        pending.append(frame)
        guard pending.count >= 3, frame.time - pending[0].time >= 0.030 else { return }
        open = true
        for sample in pending { emit(sample) }
        pending.removeAll(keepingCapacity: true)
    }

    /// A lost input block breaks the onset, not the calibrated room floor.
    func reset() {
        open = false
        last = nil
        pending.removeAll(keepingCapacity: true)
    }
}