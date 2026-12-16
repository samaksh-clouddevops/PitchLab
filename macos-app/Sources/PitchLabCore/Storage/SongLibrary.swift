import Foundation

/// Each completed import has a small catalog entry, so listing songs doesn't load every contour.
public struct SongLibrary: Sendable {
    public struct Entry: Codable, Identifiable, Sendable {
        public let id: UUID
        public let title: String
        public let hash: String
        public let imported: Date
        public let duration: Double
        public let notes: Int
        public let phrases: Int
        // Optional for catalogs written before per-song resume was added.
        public fileprivate(set) var lastPhrase: Int? = nil
        public fileprivate(set) var lastOpened: Date? = nil
    }

    private let directory: URL

    public init(directory: URL? = nil) throws {
        let files = FileManager.default
        self.directory = try directory ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true).appendingPathComponent("PitchLab/Songs")
        try files.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    public func entries() throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { folder -> Entry? in
                guard let id = UUID(uuidString: folder.lastPathComponent),
                      let data = try? Data(contentsOf: folder.appendingPathComponent("entry.json")),
                      let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.id == id else { return nil }
                return entry
            }.sorted { ($0.lastOpened ?? $0.imported) > ($1.lastOpened ?? $1.imported) }
    }

    public func bookmark(_ id: UUID, phrase: Int) throws -> Entry {
        let url = directory.appendingPathComponent(id.uuidString).appendingPathComponent("entry.json")
        var entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
        guard entry.id == id, phrase > 0, phrase <= entry.phrases else {
            throw NSError(domain: "PitchLabLibrary", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid song or phrase number."])
        }
        entry.lastPhrase = phrase
        entry.lastOpened = Date()
        try JSONEncoder().encode(entry).write(to: url, options: .atomic)
        return entry
    }

    public func open(_ id: UUID) throws -> SongAnalysis {
        let url = directory.appendingPathComponent(id.uuidString).appendingPathComponent("analysis.json")
        let result = try JSONDecoder().decode(SongAnalysis.self, from: Data(contentsOf: url))
        guard [result.vocal_stem, result.instrumental_stem, result.original_mix_path ?? result.audio_path]
            .allSatisfy({ FileManager.default.isReadableFile(atPath: $0) }) else {
            throw NSError(domain: "PitchLabLibrary", code: 1, userInfo: [NSLocalizedDescriptionKey: "A saved audio track is missing. Import the song again."])
        }
        return result
    }

    public func importSong(from source: URL, isolated: Bool, phraseLimit: Double, id: UUID = UUID(),
                           progress: @escaping @Sendable (Data) -> Void) async throws -> SongAnalysis {
        let folder = directory.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try await LocalPythonRuntime.run("cli.py", arguments: ["--audio", source.path, "--outdir", folder.path,
                "--mode", isolated ? "isolated_vocal" : "demucs_local", "--max-phrase-seconds", String(phraseLimit)], progress: progress)
            let song = try open(id)
            let entry = Entry(id: id, title: source.deletingPathExtension().lastPathComponent, hash: song.file_hash,
                              imported: Date(), duration: song.duration, notes: song.notes.count, phrases: song.phrases.count)
            try JSONEncoder().encode(entry).write(to: folder.appendingPathComponent("entry.json"), options: .atomic)
            return song
        } catch {
            // Only the fresh, unpublished import folder belongs to this attempt.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}