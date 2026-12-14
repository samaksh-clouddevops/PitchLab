import Foundation
import CSQLite

public struct PracticeSession: Codable, Identifiable, Sendable {
    public let id: String
    public let createdAt: Date
    public let songName: String
    public let fileHash: String
    public let phraseName: String
    public let result: ScoreResult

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
            """)
    }

    deinit { if let database { sqlite3_close(database) } }

    @discardableResult
    public func save(songName: String, fileHash: String, phraseName: String, result: ScoreResult) throws -> PracticeSession {
        let session = PracticeSession(songName: songName, fileHash: fileHash, phraseName: phraseName, result: result)
        let encodedResult = try JSONEncoder().encode(result)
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
        return session
    }

    public func recentSessions(limit: Int = 30) throws -> [PracticeSession] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        let sql = "SELECT id, created_at, song_name, file_hash, phrase_name, result_json FROM practice_sessions ORDER BY created_at DESC LIMIT ?;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PracticeSessionStoreError.statement(database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not prepare session query")
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(min(200, max(1, limit))))
        var sessions: [PracticeSession] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = text(statement, column: 0),
                  let songName = text(statement, column: 2),
                  let fileHash = text(statement, column: 3),
                  let phraseName = text(statement, column: 4) else { continue }
            let length = Int(sqlite3_column_bytes(statement, 5))
            guard let blob = sqlite3_column_blob(statement, 5), length > 0,
                  let result = try? JSONDecoder().decode(ScoreResult.self, from: Data(bytes: blob, count: length)) else { continue }
            let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
            sessions.append(PracticeSession(id: id, createdAt: date, songName: songName, fileHash: fileHash, phraseName: phraseName, result: result))
        }
        return sessions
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
