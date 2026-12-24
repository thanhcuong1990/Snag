import Foundation
import SQLite3

struct SQLiteError: LocalizedError {
    let message: String
    /// The file itself is unusable, so trying again cannot help.
    var isDamage = false
    var errorDescription: String? { message }
}

/// A SQLite connection used from one queue at a time.
final class SQLiteDatabase {

    enum Value {
        case text(String)
        case blob(Data)
        case number(Double)
        case integer(Int)
    }

    private let handle: OpaquePointer

    init(url: URL) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &opened, flags, nil) == SQLITE_OK, let opened else {
            let reason = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close_v2(opened)
            throw SQLiteError(message: "Cannot open \(url.lastPathComponent): \(reason)")
        }
        handle = opened
        sqlite3_busy_timeout(handle, 2_000)
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// Runs statements that take no values and return no rows.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure(sql) }
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        try query(sql, values) { _ in }
    }

    /// Calls `row` for each result row.
    func query(_ sql: String, _ values: [Value] = [], row: (Row) throws -> Void) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            throw failure(sql)
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            guard Self.bind(value, to: statement, at: Int32(offset + 1)) == SQLITE_OK else { throw failure(sql) }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw failure(sql)
            }
        }
    }

    func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            if sqlite3_get_autocommit(handle) == 0 { sqlite3_exec(handle, "ROLLBACK", nil, nil, nil) }
            throw error
        }
    }

    private static func bind(_ value: Value, to statement: OpaquePointer, at index: Int32) -> Int32 {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        switch value {
        case .text(let text): return sqlite3_bind_text(statement, index, text, -1, copy)
        case .blob(let data):
            return data.withUnsafeBytes { sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), copy) }
        case .number(let number): return sqlite3_bind_double(statement, index, number)
        case .integer(let number): return sqlite3_bind_int64(statement, index, Int64(number))
        }
    }

    private func failure(_ sql: String) -> SQLiteError {
        SQLiteError(
            message: "\(String(cString: sqlite3_errmsg(handle))) in “\(sql.prefix(60))”",
            isDamage: [SQLITE_CORRUPT, SQLITE_NOTADB].contains(sqlite3_errcode(handle)))
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func data(_ column: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }

        func number(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func integer(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
    }
}
