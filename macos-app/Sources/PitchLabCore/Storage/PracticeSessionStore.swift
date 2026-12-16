import Foundation
import CSQLite

public struct PracticeSession: Codable, Identifiable, Sendable {
    public let id: String
    public let createdAt: Date
    public let songName: String
    public let fileHash: String
    public let phraseName: String
    public fileprivate(set) var result: ScoreResult

    public init(songName: String, fileHash: String, phraseName: String, result: ScoreResult, createdAt: Date = Date()) {
        self.id = UUID().uuidString
        self.createdAt = createdAt
        self.songName = songName
        self.fileHash = fileHash
        self.phraseName = phraseName
        self.result = result
    }

    fileprivate init(id: String, createdAt: Date, songName: String, fileHash: String, phraseName: String, result: ScoreResult) {
        self.id = id
        self.createdAt = createdAt
        self.songName = songName
        self.fileHash = fileHash
        self.phraseName = phraseName
        self.result = result
    }
}

public enum PracticeSessionStoreError: Error {
    case open(String)
    case statement(String)
    case write(String)
}

/// Local SQLite history stored in the user's Application Support directory.
public final class PracticeSessionStore: @unchecked Sendable {
    public static let shared: PracticeSessionStore = {
        do { return try PracticeSessionStore() }
        catch { fatalError("Could not initialize PitchLab session storage: \(error)") }
    }()

    private var database: OpaquePointer?
    let recordingsURL: URL
    private let lock = NSLock()
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(databaseURL: URL? = nil) throws {
        let url: URL
        if let databaseURL {
            url = databaseURL
        } else {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("PitchLab", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            url = support.appendingPathComponent("practice.sqlite3")
        }
        recordingsURL = url.deletingLastPathComponent().appendingPathComponent("Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &database) == SQLITE_OK else {
            let reason = database.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown SQLite error"
            throw PracticeSessionStoreError.open(reason)
        }
        try execute("""
            CREATE TABLE IF NOT EXISTS practice_sessions (
                id TEXT PRIMARY KEY NOT NULL,
                created_at REAL NOT NULL,
                song_name TEXT NOT NULL,
                file_hash TEXT NOT NULL,
                phrase_name TEXT NOT NULL,
                result_json BLOB NOT NULL
            );
            CREATE INDEX IF NOT EXISTS practice_sessions_date ON practice_sessions(created_at DESC);
            CREATE INDEX IF NOT EXISTS practice_sessions_song_date ON practice_sessions(file_hash, created_at DESC);
            CREATE TABLE IF NOT EXISTS technique_sets (
                id TEXT PRIMARY KEY NOT NULL, target TEXT NOT NULL,
                created_at REAL NOT NULL, measurements TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS technique_target_date ON technique_sets(target, created_at DESC);
            CREATE INDEX IF NOT EXISTS technique_date ON technique_sets(created_at DESC);
            """)
    }

    deinit { if let database { sqlite3_close(database) } }

    // Drills must never appear in song scores, mastery or daily practice counts.
    public func saveTechniqueSet(_ drill: TechniqueDrill) throws {
        guard drill.complete else { throw PracticeSessionStoreError.write("Finish three repetitions first.") }
        let json = String(decoding: try JSONEncoder().encode(SavedTechniqueSet(drill)), as: UTF8.self)
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "INSERT INTO technique_sets (id, target, created_at, measurements) VALUES (?, ?, ?, ?);"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement("Could not prepare technique history.")
        }
        defer { sqlite3_finalize(statement) }
        bind(drill.id.uuidString, to: 1, in: statement)
        bind(drill.historyKey, to: 2, in: statement)
        sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)
        bind(json, to: 4, in: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw PracticeSessionStoreError.write("Could not save technique set.") }
    }

    public func previousTechniqueSet(for drill: TechniqueDrill) throws -> (date: Date, results: [TechniqueMeasurement])? {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "SELECT created_at, measurements FROM technique_sets WHERE target = ? AND id != ? ORDER BY created_at DESC, rowid DESC LIMIT 1;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement("Could not prepare technique history.")
        }
        defer { sqlite3_finalize(statement) }
        bind(drill.historyKey, to: 1, in: statement)
        bind(drill.id.uuidString, to: 2, in: statement)
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW, let json = text(statement, column: 1) else {
            throw PracticeSessionStoreError.statement("Could not read technique history.")
        }
        let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
        let data = Data(json.utf8)
        if let set = try? JSONDecoder().decode(SavedTechniqueSet.self, from: data) { return (date, set.results) }
        // Earlier Studio builds saved just the repetitions, without the originating take.
        return (date, try JSONDecoder().decode([TechniqueMeasurement].self, from: data))
    }

    func techniqueHistory(after: Date, through: Date, limit: Int) throws -> [SavedTechniqueSet] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "SELECT measurements FROM technique_sets WHERE created_at > ? AND created_at <= ? ORDER BY created_at DESC, rowid DESC LIMIT ?;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement("Could not prepare Studio history.")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, after.timeIntervalSince1970)
        sqlite3_bind_double(statement, 2, through.timeIntervalSince1970)
        sqlite3_bind_int64(statement, 3, Int64(limit))
        var sets: [SavedTechniqueSet] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return sets }
            guard step == SQLITE_ROW else { throw PracticeSessionStoreError.statement("Could not read Studio history.") }
            guard let json = text(statement, column: 0),
                  let set = try? JSONDecoder().decode(SavedTechniqueSet.self, from: Data(json.utf8)),
                  set.results.count == 3 else { continue }
            sets.append(set)
        }
    }

    @discardableResult
    public func save(songName: String, fileHash: String, phraseName: String, result: ScoreResult) throws -> PracticeSession {
        let session = PracticeSession(songName: songName, fileHash: fileHash, phraseName: phraseName, result: result)
        try insert(session)
        return session
    }

    func insert(_ session: PracticeSession) throws {
        let encodedResult = try JSONEncoder().encode(session.result)
        lock.lock(); defer { lock.unlock() }
        let sql = "INSERT INTO practice_sessions (id, created_at, song_name, file_hash, phrase_name, result_json) VALUES (?, ?, ?, ?, ?, ?);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement(database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not prepare session insert")
        }
        defer { sqlite3_finalize(statement) }
        bind(session.id, to: 1, in: statement)
        sqlite3_bind_double(statement, 2, session.createdAt.timeIntervalSince1970)
        bind(session.songName, to: 3, in: statement)
        bind(session.fileHash, to: 4, in: statement)
        bind(session.phraseName, to: 5, in: statement)
        _ = encodedResult.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, 6, bytes.baseAddress, Int32(bytes.count), transient)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw PracticeSessionStoreError.write(database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not save session")
        }
    }

    public func deletePerformance(_ session: PracticeSession) throws {
        let folder = try performanceFolder(session)
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "DELETE FROM practice_sessions WHERE id = ? AND file_hash = ? AND phrase_name = ?;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement("Could not prepare recording deletion")
        }
        defer { sqlite3_finalize(statement) }
        bind(session.id, to: 1, in: statement)
        bind(session.fileHash, to: 2, in: statement)
        bind(session.phraseName, to: 3, in: statement)
        // Remove audio first: a failed filesystem operation must leave a visible, retryable entry.
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw PracticeSessionStoreError.write("Could not delete the performance score")
        }
    }

    /// Scores are immutable after saving, except for this optional self-report.
    public func setComfort(_ comfortable: Bool?, for session: PracticeSession) throws -> PracticeSession {
        var updated = session
        updated.result.feltComfortable = comfortable
        let encoded = try JSONEncoder().encode(updated.result)
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "UPDATE practice_sessions SET result_json = ? WHERE id = ?;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement("Could not prepare comfort rating.")
        }
        defer { sqlite3_finalize(statement) }
        _ = encoded.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32($0.count), transient) }
        bind(session.id, to: 2, in: statement)
        guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(database) == 1 else {
            throw PracticeSessionStoreError.write("Could not save comfort rating.")
        }
        return updated
    }

    public func recentSessions(limit: Int = 30, offset: Int = 0, fileHash: String? = nil) throws -> [PracticeSession] {
        var sessions: [PracticeSession] = []
        try readSessions(limit: min(200, max(1, limit)), offset: offset, fileHash: fileHash) { sessions.append($0) }
        return sessions
    }

    /// One ordered snapshot. Mastery needs older phrases beyond the first history page.
    /// The visitor runs under the store lock; it must not re-enter the store.
    func readSessions(limit: Int, offset: Int, fileHash: String?, visit: (PracticeSession) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let filter = fileHash == nil ? "" : "WHERE file_hash = ?3"
        let sql = "SELECT id, created_at, song_name, file_hash, phrase_name, result_json FROM practice_sessions \(filter) ORDER BY created_at DESC, rowid DESC LIMIT ?1 OFFSET ?2;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement(database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not prepare session query")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(limit))
        sqlite3_bind_int64(statement, 2, Int64(max(0, offset)))
        if let fileHash { bind(fileHash, to: 3, in: statement) }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw PracticeSessionStoreError.statement(database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not read history")
            }
            guard let id = text(statement, column: 0),
                  let songName = text(statement, column: 2),
                  let fileHash = text(statement, column: 3),
                  let phraseName = text(statement, column: 4) else { continue }
            let length = Int(sqlite3_column_bytes(statement, 5))
            guard let blob = sqlite3_column_blob(statement, 5), length > 0,
                  let result = try? JSONDecoder().decode(ScoreResult.self, from: Data(bytes: blob, count: length)) else { continue }
            let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
            try visit(PracticeSession(id: id, createdAt: date, songName: songName, fileHash: fileHash, phraseName: phraseName, result: result))
        }
    }

    private func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &errorMessage) == SQLITE_OK else {
            let reason = errorMessage.map { String(cString: $0) } ?? "Could not initialize session storage"
            sqlite3_free(errorMessage)
            throw PracticeSessionStoreError.write(reason)
        }
    }

    private func bind(_ value: String, to index: Int32, in statement: OpaquePointer) {
        _ = value.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
    }

    private func text(_ statement: OpaquePointer, column: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: value)
    }
}
