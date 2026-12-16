import Foundation

public final class VocalCoachService: Sendable {
    public static let shared = VocalCoachService()
    
    public init() {}
    
    public func analyzeVocalTake(
        audioPath: String,
        pitchAccuracy: Double,
        centsError: Double
    ) async throws -> CompleteVocalTakeReport {
        let data = try await LocalPythonRuntime.run("coach_cli.py", arguments: [
            "--audio", audioPath, "--pitch_acc", String(pitchAccuracy), "--cents_err", String(centsError)
        ])
        return try JSONDecoder().decode(CompleteVocalTakeReport.self, from: data)
    }
}
