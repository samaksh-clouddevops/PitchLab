import Foundation

public final class VocalCoachService: Sendable {
    public static let shared = VocalCoachService()
    
    public init() {}
    
    public func analyzeVocalTake(
        audioPath: String,
        pitchAccuracy: Double = 90.0,
        centsError: Double = 10.0
    ) async throws -> CompleteVocalTakeReport {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let pipe = Pipe()
                
                process.executableURL = URL(fileURLWithPath: "/Users/samaksh/Documents/GTAVI/PitchLab/.venv/bin/python")
                process.arguments = [
                    "/Users/samaksh/Documents/GTAVI/PitchLab/analysis-engine/coach_cli.py",
                    "--audio", audioPath,
                    "--pitch_acc", String(format: "%.1f", pitchAccuracy),
                    "--cents_err", String(format: "%.1f", centsError)
                ]
                process.standardOutput = pipe
                
                do {
                    try process.run()
                    process.waitUntilExit()
                    
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let decoder = JSONDecoder()
                    let report = try decoder.decode(CompleteVocalTakeReport.self, from: data)
                    continuation.resume(returning: report)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
