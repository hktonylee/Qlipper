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
    var thumbnail: Data?
    var payloadTag: Data?
}

// Only this small encrypted preview is read while searching multi-format entries.
private struct Preview: Codable {
    let text: String
    let thumbnail: Data?
    let payloadTag: Data
}

// Accessed only by the history actor after initialization.
private final class Database {
    let handle: OpaquePointer

    init(path: String, now: Date) throws {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw HistoryError.database
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
        try execute("CREATE TABLE IF NOT EXISTS clips (id INTEGER PRIMARY KEY, box BLOB NOT NULL, created INTEGER NOT NULL)")
        // Legacy clips have no copy time. Start their retention clock at migration.
        try addColumnIfMissing("created", definition: "INTEGER NOT NULL DEFAULT \(Int64(now.timeIntervalSince1970))")
        try addColumnIfMissing("payload", definition: "BLOB")
        try execute("CREATE INDEX IF NOT EXISTS clips_created ON clips(created)")
    }

    private func addColumnIfMissing(_ name: String, definition: String) throws {
        let statement = try prepare("SELECT 1 FROM pragma_table_info('clips') WHERE name='\(name)'")
        let status = sqlite3_step(statement)
        sqlite3_finalize(statement)
        if status == SQLITE_DONE {
            try execute("ALTER TABLE clips ADD COLUMN \(name) \(definition)")
        } else if status != SQLITE_ROW {
            throw HistoryError.database
        }
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw HistoryError.database }
    }

    func prune(_ policy: Retention, now: Date) throws {
        var conditions = [String]()
        if let count = policy.count, count > 0 {
            conditions.append("id <= (SELECT id FROM clips ORDER BY id DESC LIMIT 1 OFFSET \(count))")
        }
        if let days = policy.days, days > 0 {
            let cutoff = now.timeIntervalSince1970 - Double(days) * 86400
            conditions.append("created <= \(cutoff)")
        }
        if !conditions.isEmpty {
            try execute("DELETE FROM clips WHERE " + conditions.joined(separator: " OR "))
        }
    }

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

    private var retention: Retention

    init(path: String, key: SymmetricKey, retention: Retention = Retention(), now: Date = Date()) throws {
        db = try Database(path: path, now: now)
        self.key = key
        self.retention = retention
        try db.prune(retention, now: now)
    }

    func apply(_ policy: Retention, now: Date = Date()) throws {
        try db.prune(policy, now: now)
        retention = policy
    }

    func expire(now: Date = Date()) throws {
        try db.prune(Retention(days: retention.days), now: now)
    }

    private func nextClip(_ statement: OpaquePointer) throws -> Clip? {
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 1) else {
            throw HistoryError.database
        }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 1)))
        let box = try AES.GCM.SealedBox(combined: data)
        let decrypted = try AES.GCM.open(box, using: key)
        let id = sqlite3_column_int64(statement, 0)
        if sqlite3_column_int(statement, 2) == 0 {
            return Clip(id: id, text: String(decoding: decrypted, as: UTF8.self))
        }
        let preview = try PropertyListDecoder().decode(Preview.self, from: decrypted)
        return Clip(id: id, text: preview.text, thumbnail: preview.thumbnail, payloadTag: preview.payloadTag)
    }

    private func latestClip() throws -> Clip? {
        let statement = try db.prepare("SELECT id, box, payload IS NOT NULL FROM clips ORDER BY id DESC LIMIT 1")
        defer { sqlite3_finalize(statement) }
        return try nextClip(statement)
    }

    func delete(_ clip: Clip) throws {
        // Expiry can free a row ID while the picker is open.
        let statement = try db.prepare("SELECT id, box, payload IS NOT NULL FROM clips WHERE id = \(clip.id)")
        defer { sqlite3_finalize(statement) }
        guard try nextClip(statement) == clip else { return }
        try db.execute("DELETE FROM clips WHERE id = \(clip.id)")
    }

    func moveToTop(_ clip: Clip) throws {
        // Expiry can free a row ID while the picker is open.
        let statement = try db.prepare("""
            SELECT id, box, payload IS NOT NULL FROM clips
            WHERE id = \(clip.id) AND id < (SELECT MAX(id) FROM clips)
            """)
        defer { sqlite3_finalize(statement) }
        guard try nextClip(statement) == clip else { return }
        try db.execute("UPDATE clips SET id = (SELECT MAX(id) + 1 FROM clips) WHERE id = \(clip.id)")
    }

    func append(_ text: String, now: Date = Date()) throws {
        try append(PasteboardContent(text), now: now)
    }

    func content(for clip: Clip) throws -> PasteboardContent {
        guard let tag = clip.payloadTag else { return PasteboardContent(clip.text) }
        let statement = try db.prepare("SELECT payload FROM clips WHERE id = ?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, clip.id)
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else {
            throw HistoryError.database
        }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        let box = try AES.GCM.SealedBox(combined: data)
        // Expiry can free a row ID while its preview is still on screen.
        guard box.tag == tag else { throw HistoryError.database }
        return try PropertyListDecoder().decode(PasteboardContent.self, from: AES.GCM.open(box, using: key))
    }

    func thumbnail(for clip: Clip, maxPixels: Int) throws -> Data? {
        try content(for: clip).thumbnail(maxPixels: maxPixels)
    }

    func append(_ content: PasteboardContent, now: Date = Date()) throws {
        let text = content.title
        if let latest = try latestClip(), latest.text == text, try self.content(for: latest) == content {
            return
        }
        let statement = try db.prepare("INSERT INTO clips (box, created, payload) VALUES (?, ?, ?)")
        defer { sqlite3_finalize(statement) }
        let preview: Data
        if content == PasteboardContent(text) {
            preview = Data(text.utf8)
        } else {
            let encoder = PropertyListEncoder()
            let payload = try AES.GCM.seal(encoder.encode(content), using: key)
            try bind(payload, to: statement, at: 3)
            preview = try encoder.encode(Preview(text: text, thumbnail: content.thumbnail(), payloadTag: payload.tag))
        }
        try bind(AES.GCM.seal(preview, using: key), to: statement, at: 1)
        guard sqlite3_bind_int64(statement, 2, Int64(now.timeIntervalSince1970)) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else { throw HistoryError.database }
        try db.prune(retention, now: now)
    }

    private func bind(_ box: AES.GCM.SealedBox, to statement: OpaquePointer, at index: Int32) throws {
        guard let bytes = box.combined else { throw HistoryError.invalidKey }
        try bytes.withUnsafeBytes { buffer in
            guard sqlite3_bind_blob64(statement, index, buffer.baseAddress, UInt64(buffer.count),
                                      unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw HistoryError.database
            }
        }
    }

    // Decrypt during search so the database needs no plaintext search index.
    func page(matching query: String, before: Int64 = .max, limit: Int = 100) async throws -> [Clip] {
        let statement = try db.prepare("SELECT id, box, payload IS NOT NULL FROM clips WHERE id < ? ORDER BY id DESC")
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
            guard let clip = try nextClip(statement) else { break }
            if query.isEmpty || clip.text.localizedCaseInsensitiveContains(query) {
                clips.append(clip)
            }
        }
        return clips
    }
}
