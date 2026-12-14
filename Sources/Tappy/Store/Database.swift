import Foundation
import SQLite3

final class Database {
    private var db: OpaquePointer?
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let dir = Self.supportDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("tappy.sqlite").path
        // FULLMUTEX: extra safety if a call ever slips off the store queue.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &db, flags, nil) != SQLITE_OK {
            fatalError("Unable to open database at \(path)")
        }
        migrate()
    }

    deinit {
        sqlite3_close(db)
    }

    static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Tappy", isDirectory: true)
    }

    private func migrate() {
        exec("""
        CREATE TABLE IF NOT EXISTS daily_key_counts (
          day TEXT NOT NULL,
          key_code INTEGER NOT NULL,
          key_name TEXT NOT NULL,
          count INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (day, key_code)
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS daily_combo_counts (
          day TEXT NOT NULL,
          combo_id TEXT NOT NULL,
          combo_name TEXT NOT NULL,
          count INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (day, combo_id)
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
        """)
    }

    func applyUpserts(day: String, counts: [(keyCode: Int, keyName: String, count: Int)]) {
        guard !counts.isEmpty else { return }
        exec("BEGIN TRANSACTION;")
        defer { exec("COMMIT;") }

        let sql = """
        INSERT INTO daily_key_counts (day, key_code, key_name, count)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(day, key_code) DO UPDATE SET
          count = count + excluded.count,
          key_name = excluded.key_name;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        for item in counts {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            _ = day.withCString { cDay in
                sqlite3_bind_text(stmt, 1, cDay, -1, SQLITE_TRANSIENT)
            }
            sqlite3_bind_int(stmt, 2, Int32(item.keyCode))
            _ = item.keyName.withCString { cName in
                sqlite3_bind_text(stmt, 3, cName, -1, SQLITE_TRANSIENT)
            }
            sqlite3_bind_int(stmt, 4, Int32(item.count))
            _ = sqlite3_step(stmt)
        }
    }

    func total(for day: String) -> Int {
        let sql = "SELECT COALESCE(SUM(count), 0) FROM daily_key_counts WHERE day = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        _ = day.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int(stmt, 0))
        }
        return 0
    }

    func counts(for day: String) -> [(keyCode: Int, keyName: String, count: Int)] {
        let sql = "SELECT key_code, key_name, count FROM daily_key_counts WHERE day = ? ORDER BY count DESC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        _ = day.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }

        var rows: [(keyCode: Int, keyName: String, count: Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let code = Int(sqlite3_column_int(stmt, 0))
            guard let namePtr = sqlite3_column_text(stmt, 1) else { continue }
            let name = String(cString: namePtr)
            let count = Int(sqlite3_column_int(stmt, 2))
            rows.append((code, name, count))
        }
        return rows
    }

    func dailyTotals(from: String, to: String) -> [(day: String, total: Int)] {
        let sql = """
        SELECT day, SUM(count) AS total
        FROM daily_key_counts
        WHERE day >= ? AND day <= ?
        GROUP BY day
        ORDER BY day ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        _ = from.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }
        _ = to.withCString { sqlite3_bind_text(stmt, 2, $0, -1, SQLITE_TRANSIENT) }

        var rows: [(day: String, total: Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let dayPtr = sqlite3_column_text(stmt, 0) else { continue }
            let day = String(cString: dayPtr)
            let total = Int(sqlite3_column_int(stmt, 1))
            rows.append((day, total))
        }
        return rows
    }

    func applyComboUpserts(day: String, counts: [(comboId: String, comboName: String, count: Int)]) {
        guard !counts.isEmpty else { return }
        exec("BEGIN TRANSACTION;")
        defer { exec("COMMIT;") }

        let sql = """
        INSERT INTO daily_combo_counts (day, combo_id, combo_name, count)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(day, combo_id) DO UPDATE SET
          count = count + excluded.count,
          combo_name = excluded.combo_name;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        for item in counts {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            _ = day.withCString { cDay in
                sqlite3_bind_text(stmt, 1, cDay, -1, SQLITE_TRANSIENT)
            }
            _ = item.comboId.withCString { cId in
                sqlite3_bind_text(stmt, 2, cId, -1, SQLITE_TRANSIENT)
            }
            _ = item.comboName.withCString { cName in
                sqlite3_bind_text(stmt, 3, cName, -1, SQLITE_TRANSIENT)
            }
            sqlite3_bind_int(stmt, 4, Int32(item.count))
            _ = sqlite3_step(stmt)
        }
    }

    func comboCounts(for day: String) -> [(comboId: String, comboName: String, count: Int)] {
        let sql = """
        SELECT combo_id, combo_name, count
        FROM daily_combo_counts
        WHERE day = ?
        ORDER BY count DESC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        _ = day.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }

        var rows: [(comboId: String, comboName: String, count: Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
            guard let namePtr = sqlite3_column_text(stmt, 1) else { continue }
            let id = String(cString: idPtr)
            let name = String(cString: namePtr)
            let count = Int(sqlite3_column_int(stmt, 2))
            rows.append((id, name, count))
        }
        return rows
    }

    func keyHistory(keyCode: Int, from: String, to: String) -> [(day: String, count: Int)] {
        let sql = """
        SELECT day, count
        FROM daily_key_counts
        WHERE key_code = ? AND day >= ? AND day <= ?
        ORDER BY day ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(keyCode))
        _ = from.withCString { sqlite3_bind_text(stmt, 2, $0, -1, SQLITE_TRANSIENT) }
        _ = to.withCString { sqlite3_bind_text(stmt, 3, $0, -1, SQLITE_TRANSIENT) }

        var rows: [(day: String, count: Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let dayPtr = sqlite3_column_text(stmt, 0) else { continue }
            let day = String(cString: dayPtr)
            let count = Int(sqlite3_column_int(stmt, 1))
            rows.append((day, count))
        }
        return rows
    }

    private func exec(_ sql: String) {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            if let err {
                sqlite3_free(err)
            }
        }
    }
}
