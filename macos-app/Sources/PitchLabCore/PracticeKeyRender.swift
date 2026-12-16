import Foundation

/// Retain this alongside the player. Only the private render directory is disposable.
public final class PracticeKeyRender: Sendable {
    private let root: URL
    private var folder: URL { root.appendingPathComponent("render") }
    public var voice: URL { folder.appendingPathComponent("voice.wav") }
    private var backing: URL { folder.appendingPathComponent("backing.wav") }
    private struct Key: Hashable, Sendable {
        let voice: StemVersion
        let backing: StemVersion?
        let steps: Int
        let preview: ClosedRange<Double>?
    }
    // A player also retains its own render, so eviction cannot delete playing audio.
    private static let renders = PracticeAssetCache<Key, PracticeKeyRender>(limit: 512 * 1024 * 1024)

    private init() throws {
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent("PitchLabKey-\(UUID().uuidString)")
        try files.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        root = url
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    public static func prepare(original: SongAnalysis, steps: Int) async throws -> (SongAnalysis, PracticeKeyRender?) {
        guard steps != 0 else { return (original, nil) }
        let files = try await render(original, steps: steps, preview: nil)
        // Isolated imports already have a silent backing with the correct duration.
        let music = original.separation_mode == "isolated_vocal" ? original.instrumental_stem : files.backing.path
        return (PracticeKey.transpose(original, steps: steps, voice: files.voice.path, backing: music), files)
    }

    public static func preview(original: SongAnalysis, steps: Int, range: ClosedRange<Double>) async throws -> PracticeKeyRender {
        try await render(original, steps: steps, preview: range)
    }

    private static func render(_ original: SongAnalysis, steps: Int, preview: ClosedRange<Double>?) async throws -> PracticeKeyRender {
        guard PracticeKey.offsets.contains(steps), steps != 0 else {
            throw NSError(domain: "PitchLabKey", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid practice key offset."])
        }
        let needsBacking = preview == nil && original.separation_mode != "isolated_vocal"
        let key = try Key(voice: StemVersion(original.vocal_stem),
                          backing: needsBacking ? StemVersion(original.instrumental_stem) : nil,
                          steps: steps, preview: preview)
        return try await renders.value(for: key, cost: { files in
            let voice = (try? StemVersion(files.voice.path).size) ?? 0
            let backing = (try? StemVersion(files.backing.path).size) ?? 0
            return max(8 * 1024 * 1024, voice + backing)
        }, valid: { files in
            FileManager.default.isReadableFile(atPath: files.voice.path) &&
                (!needsBacking || FileManager.default.isReadableFile(atPath: files.backing.path))
        }) {
            try await generate(original, steps: steps, preview: preview)
        }
    }

    private static func generate(_ original: SongAnalysis, steps: Int, preview: ClosedRange<Double>?) async throws -> PracticeKeyRender {
        let files = try PracticeKeyRender()
        var args = ["--vocal", original.vocal_stem, "--steps", String(steps), "--folder", files.folder.path]
        if let preview {
            args += ["--preview", String(preview.lowerBound), String(preview.upperBound)]
        } else if original.separation_mode != "isolated_vocal" {
            args += ["--backing", original.instrumental_stem]
        }
        try await LocalPythonRuntime.run("practice_key.py", arguments: args)
        guard FileManager.default.isReadableFile(atPath: files.voice.path),
              preview != nil || original.separation_mode == "isolated_vocal" || FileManager.default.isReadableFile(atPath: files.backing.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return files
    }
}