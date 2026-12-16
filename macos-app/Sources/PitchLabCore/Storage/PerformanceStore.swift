import Foundation

/// Keep large contours and microphone audio out of normal score history queries.
public struct PerformanceAssets: Sendable {
    public let voice: URL
    public let contour: [PitchContourPoint]
}

extension PracticeSessionStore {
    func performanceFolder(_ session: PracticeSession) throws -> URL {
        guard session.result.keyContext?.mode == "Performance",
              let id = UUID(uuidString: session.id), id.uuidString == session.id else {
            throw PerformanceError.incompatible
        }
        return recordingsURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func performances(fileHash: String, songID: UUID) throws -> [PracticeSession] {
        var takes: [PracticeSession] = []
        try readSessions(limit: -1, offset: 0, fileHash: fileHash) { session in
            guard let context = session.result.keyContext, context.mode == "Performance",
                  context.songID == songID else { return }
            takes.append(session)
        }
        return takes
    }

    public func performanceAssets(_ session: PracticeSession) throws -> PerformanceAssets {
        let folder = try performanceFolder(session)
        let voice = folder.appendingPathComponent("voice.wav")
        guard FileManager.default.isReadableFile(atPath: voice.path) else { throw PerformanceError.incompatible }
        let data = try Data(contentsOf: folder.appendingPathComponent("contour.json"))
        return PerformanceAssets(voice: voice, contour: try JSONDecoder().decode([PitchContourPoint].self, from: data))
    }

    @discardableResult
    public func savePerformance(song: SongAnalysis, songID: UUID, steps: Int, level: SkillLevel, guide: Bool,
                                capture: PerformanceCapture, songStartHost: Double, timing: PracticeCaptureTiming,
                                samples: [PitchContourPoint]) throws -> PracticeSession {
        let wav = try capture.finish(songStartHost: songStartHost, timing: timing)
        // Sample timestamps are host seconds until this point. Use exactly the same
        // calibrated origin as the WAV, not delivery times from the main queue.
        let origin = songStartHost + Double(timing.milliseconds) / 1000
        let contour = samples.compactMap { point -> PitchContourPoint? in
            let time = point.t - origin
            guard time >= 0, time < capture.duration, point.f0.isFinite, point.f0 > 0,
                  point.c.isFinite, point.c >= 0.65 else { return nil }
            return PitchContourPoint(t: time, f0: point.f0, c: point.c)
        }.sorted { $0.t < $1.t }
        var score = PitchScorer.evaluateAttempt(userContour: contour.map { ($0.t, $0.f0) },
            targetNotes: song.phrases.flatMap(\.notes), tolerance: level,
            referenceContour: song.pitch_contour, fixedWindows: true)
        guard score.noteResults.contains(where: { $0.voicedFrameCount >= 3 }) else { throw PerformanceError.silent }
        score.keyContext = PracticeKeyContext(songID: songID, phrases: song.phrases.map(\.id), steps: steps,
            rate: 1, tolerance: level, mode: "Performance", matchOctaves: false)
        score.completedSelection = true
        score.isLoopPass = false
        score.usedVocalGuide = guide
        let name = URL(fileURLWithPath: song.audio_path).deletingPathExtension().lastPathComponent
        let session = PracticeSession(songName: name, fileHash: song.file_hash, phraseName: "Full song · Performance", result: score)
        let folder = try performanceFolder(session)
        let files = FileManager.default
        try files.createDirectory(at: recordingsURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try JSONEncoder().encode(contour).write(to: folder.appendingPathComponent("contour.json"))
            try wav.write(to: folder.appendingPathComponent("voice.wav"))
            try insert(session)
            return session
        } catch {
            try files.removeItem(at: folder)
            throw error
        }
    }
}