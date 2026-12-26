import CryptoKit
import Foundation
import SQLite3

/// SQLite database whose item details and contents are AES-GCM encrypted.
/// Each write is committed before returning, so a crash can't lose a saved copy.
public final class Store {
    private var db: OpaquePointer?
    private let key: SymmetricKey
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(url: URL, key: SymmetricKey) throws {
        self.key = key
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw failure() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try exec("PRAGMA synchronous = FULL")
        try exec("PRAGMA secure_delete = ON")
        try exec("CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY, meta BLOB NOT NULL, content BLOB NOT NULL)")
        try exec("CREATE TABLE IF NOT EXISTS days (day TEXT PRIMARY KEY, count INTEGER NOT NULL)")
    }

    deinit { sqlite3_close(db) }

    /// Keyed hash, so the ids on disk reveal nothing about the contents.
    public func identifier(for data: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: data, using: key).map { String(format: "%02x", $0) }.joined()
    }

    public func loadClips() throws -> [Clip] {
        var clips: [Clip] = []
        try query("SELECT meta FROM clips") { row in
            clips.append(try JSONDecoder().decode(Clip.self, from: self.open(self.blob(row, 0))))
        }
        return clips
    }

    public func loadDays() throws -> [String: Int] {
        var days: [String: Int] = [:]
        try query("SELECT day, count FROM days") { row in
            days[String(cString: sqlite3_column_text(row, 0))] = Int(sqlite3_column_int64(row, 1))
        }
        return days
    }

    public func content(of id: String) throws -> ClipContent? {
        var content: ClipContent?
        try query("SELECT content FROM clips WHERE id = ?", [.text(id)]) { row in
            content = try PropertyListDecoder().decode(ClipContent.self, from: self.open(self.blob(row, 0)))
        }
        return content
    }

    public func insert(_ clip: Clip, content: ClipContent) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try query("INSERT OR REPLACE INTO clips (id, meta, content) VALUES (?, ?, ?)",
                  [.text(clip.id), .blob(try seal(JSONEncoder().encode(clip))), .blob(try seal(encoder.encode(content)))])
    }

    public func update(_ clip: Clip) throws {
        try query("UPDATE clips SET meta = ? WHERE id = ?",
                  [.blob(try seal(JSONEncoder().encode(clip))), .text(clip.id)])
    }

    public func delete(id: String) throws {
        try query("DELETE FROM clips WHERE id = ?", [.text(id)])
    }

    public func countCopy(on day: String) throws {
        try query("INSERT INTO days VALUES (?, 1) ON CONFLICT(day) DO UPDATE SET count = count + 1", [.text(day)])
    }

    // MARK: - Encryption

    private func seal(_ data: Data) throws -> Data {
        guard let sealed = try AES.GCM.seal(data, using: key).combined else { throw VaultError("Encryption failed.") }
        return sealed
    }

    private func open(_ data: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }

    // MARK: - SQLite

    private enum Value { case text(String), blob(Data) }

    private func failure() -> VaultError {
        VaultError("History database error: " + (db.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"))
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func blob(_ row: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(row, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
    }

    private func query(_ sql: String, _ values: [Value] = [], row: ((OpaquePointer) throws -> Void)? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let status: Int32
            switch value {
            case .text(let text): status = sqlite3_bind_text(statement, position, text, -1, Self.transient)
            case .blob(let data):
                status = data.withUnsafeBytes {
                    sqlite3_bind_blob64(statement, position, $0.baseAddress, sqlite3_uint64($0.count), Self.transient)
                }
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row?(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }
}
