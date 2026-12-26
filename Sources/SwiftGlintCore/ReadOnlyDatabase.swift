import Foundation
import SQLite3

/// A connection and its prepared statements are used under DictionaryStore's lock.
final class ReadOnlyDatabase {
    private let connection: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]

    init?(url: URL, checking schemaProbe: String) {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            return nil
        }
        var probe: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, schemaProbe, -1, &probe, nil)
        let checked = prepared == SQLITE_OK && sqlite3_step(probe) == SQLITE_DONE
        sqlite3_finalize(probe)
        guard checked else {
            sqlite3_close(handle)
            return nil
        }
        connection = handle
        sqlite3_exec(handle, "PRAGMA cache_size = -256; PRAGMA trusted_schema = OFF;", nil, nil, nil)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(connection)
    }

    func rows<Row>(_ sql: String, _ arguments: [String] = [], map: (OpaquePointer) -> Row) -> [Row] {
        guard let statement = statement(for: sql) else { return [] }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, argument) in arguments.enumerated() {
            let result = argument.withCString {
                sqlite3_bind_text(statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard result == SQLITE_OK else { return [] }
        }
        var rows: [Row] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            rows.append(map(statement))
            result = sqlite3_step(statement)
        }
        return result == SQLITE_DONE ? rows : []
    }

    func metadata(_ key: String) -> String? {
        rows("SELECT value FROM metadata WHERE key = ?", [key]) { Self.text($0, 0) }.first
    }

    static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private func statement(for sql: String) -> OpaquePointer? {
        if let existing = statements[sql] { return existing }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            sqlite3_finalize(statement)
            return nil
        }
        statements[sql] = statement
        return statement
    }
}
