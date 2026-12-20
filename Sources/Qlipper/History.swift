import Security
import CryptoKit
import Foundation
import SQLite3

enum HistoryError: Error {
    case database, invalidKey, keychain(OSStatus)
}

func historyKey(createIfMissing: Bool) throws -> SymmetricKey {
    let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.qlipper.history",
        kSecAttrAccount as String: "encryption-key"
    ]
    var result: CFTypeRef?
    var query = item
    query[kSecReturnData as String] = true
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecSuccess {
        guard let data = result as? Data, data.count == 32 else { throw HistoryError.invalidKey }
        return SymmetricKey(data: data)
    }
    guard status == errSecItemNotFound else { throw HistoryError.keychain(status) }
    guard createIfMissing else { throw HistoryError.invalidKey }

    let key = SymmetricKey(size: .bits256)
    var record = item
    record[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    let added = SecItemAdd(record as CFDictionary, nil)
    guard added == errSecSuccess else { throw HistoryError.keychain(added) }
    return key
}

struct Clip: Sendable, Equatable {
    let id: Int64
    let text: String
}

// Accessed only by the history actor after initialization.
private final class Database {
    let handle: OpaquePointer

    init(path: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw HistoryError.database
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
        guard sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS clips (id INTEGER PRIMARY KEY, box BLOB NOT NULL)",
                           nil, nil, nil) == SQLITE_OK else { throw HistoryError.database }
    }

    deinit { sqlite3_close(handle) }

    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw HistoryError.database
        }
        return statement
    }
}

actor History {
    private let db: Database
    private let key: SymmetricKey

    init(path: String, key: SymmetricKey) throws {
        db = try Database(path: path)
        self.key = key
    }

    func append(_ text: String) throws {
        let box = try AES.GCM.seal(Data(text.utf8), using: key)
        guard let bytes = box.combined else { throw HistoryError.invalidKey }
        let statement = try db.prepare("INSERT INTO clips (box) VALUES (?)")
        defer { sqlite3_finalize(statement) }
        try bytes.withUnsafeBytes { buffer in
            guard sqlite3_bind_blob64(statement, 1, buffer.baseAddress, UInt64(buffer.count),
                                      unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_DONE else { throw HistoryError.database }
        }
    }

    // Decrypt during search so the database needs no plaintext search index.
    func page(matching query: String, before: Int64 = .max, limit: Int = 100) async throws -> [Clip] {
        let statement = try db.prepare("SELECT id, box FROM clips WHERE id < ? ORDER BY id DESC")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, before)
        var clips = [Clip]()
        var scanned = 0
        while clips.count < limit {
            if scanned.isMultiple(of: 128) {
                await Task.yield()
                try Task.checkCancellation()
            }
            scanned += 1
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 1) else {
                throw HistoryError.database
            }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
            let box = try AES.GCM.SealedBox(combined: data)
            let text = String(decoding: try AES.GCM.open(box, using: key), as: UTF8.self)
            if query.isEmpty || text.localizedCaseInsensitiveContains(query) {
                clips.append(Clip(id: sqlite3_column_int64(statement, 0), text: text))
            }
        }
        return clips
    }
}
