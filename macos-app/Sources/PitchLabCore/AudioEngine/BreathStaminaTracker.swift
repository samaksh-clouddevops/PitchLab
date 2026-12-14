import Foundation

public final class BreathStaminaTracker: @unchecked Sendable {
    public private(set) var isTracking = false
    private var startTime: Date?
    public private(set) var elapsedSeconds: Double = 0.0
    
    public init() {}
    
    public func start() {
        isTracking = true
        startTime = Date()
        elapsedSeconds = 0.0
    }
    
    public func update() -> Double {
        guard isTracking, let start = startTime else { return elapsedSeconds }
        elapsedSeconds = Date().timeIntervalSince(start)
        return elapsedSeconds
    }
    
    public func stop() -> Double {
        if let start = startTime {
            elapsedSeconds = Date().timeIntervalSince(start)
        }
        isTracking = false
        startTime = nil
        return elapsedSeconds
    }
    
    public static func evaluateTier(mptSeconds: Double) -> String {
        if mptSeconds < 12.0 {
            return "Beginner (<12s)"
        } else if mptSeconds <= 22.0 {
            return "Intermediate (12-22s)"
        } else {
            return "Advanced (>22s)"
        }
    }
}
