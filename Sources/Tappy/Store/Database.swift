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
        exec("""
        CREATE TABLE IF NOT EXISTS daily_mouse_stats (
          day TEXT PRIMARY KEY,
          clicks_left INTEGER NOT NULL DEFAULT 0,
          clicks_right INTEGER NOT NULL DEFAULT 0,
          clicks_middle INTEGER NOT NULL DEFAULT 0,
          clicks_forward INTEGER NOT NULL DEFAULT 0,
          clicks_back INTEGER NOT NULL DEFAULT 0,
          clicks_other INTEGER NOT NULL DEFAULT 0,
          scroll_up INTEGER NOT NULL DEFAULT 0,
          scroll_down INTEGER NOT NULL DEFAULT 0,
          distance_px INTEGER NOT NULL DEFAULT 0
        );
        """)
        // Existing installs may predate forward/back columns (or only have clicks_side).
        exec("ALTER TABLE daily_mouse_stats ADD COLUMN clicks_forward INTEGER NOT NULL DEFAULT 0;")
        exec("ALTER TABLE daily_mouse_stats ADD COLUMN clicks_back INTEGER NOT NULL DEFAULT 0;")
        exec("ALTER TABLE daily_mouse_stats ADD COLUMN clicks_side INTEGER NOT NULL DEFAULT 0;")
        exec("ALTER TABLE daily_mouse_stats ADD COLUMN clicks_double INTEGER NOT NULL DEFAULT 0;")
        // One-time fold of legacy combined side clicks into back (cannot split retrospectively).
        exec("""
        UPDATE daily_mouse_stats
        SET clicks_back = clicks_back + clicks_side,
            clicks_side = 0
        WHERE clicks_side > 0;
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

    func applyMouseUpsert(day: String, delta: MouseDayStats) {
        guard delta.hasActivity else { return }
        let sql = """
        INSERT INTO daily_mouse_stats (
          day, clicks_left, clicks_right, clicks_middle, clicks_forward, clicks_back, clicks_other,
          clicks_double, scroll_up, scroll_down, distance_px
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(day) DO UPDATE SET
          clicks_left = clicks_left + excluded.clicks_left,
          clicks_right = clicks_right + excluded.clicks_right,
          clicks_middle = clicks_middle + excluded.clicks_middle,
          clicks_forward = clicks_forward + excluded.clicks_forward,
          clicks_back = clicks_back + excluded.clicks_back,
          clicks_other = clicks_other + excluded.clicks_other,
          clicks_double = clicks_double + excluded.clicks_double,
          scroll_up = scroll_up + excluded.scroll_up,
          scroll_down = scroll_down + excluded.scroll_down,
          distance_px = distance_px + excluded.distance_px;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        _ = day.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }
        sqlite3_bind_int(stmt, 2, Int32(delta.clicksLeft))
        sqlite3_bind_int(stmt, 3, Int32(delta.clicksRight))
        sqlite3_bind_int(stmt, 4, Int32(delta.clicksMiddle))
        sqlite3_bind_int(stmt, 5, Int32(delta.clicksForward))
        sqlite3_bind_int(stmt, 6, Int32(delta.clicksBack))
        sqlite3_bind_int(stmt, 7, Int32(delta.clicksOther))
        sqlite3_bind_int(stmt, 8, Int32(delta.clicksDouble))
        sqlite3_bind_int(stmt, 9, Int32(delta.scrollUp))
        sqlite3_bind_int(stmt, 10, Int32(delta.scrollDown))
        sqlite3_bind_int64(stmt, 11, Int64(delta.distancePx))
        _ = sqlite3_step(stmt)
    }

    func mouseStats(for day: String) -> MouseDayStats {
        let sql = """
        SELECT clicks_left, clicks_right, clicks_middle, clicks_forward, clicks_back, clicks_other,
               clicks_double, scroll_up, scroll_down, distance_px
        FROM daily_mouse_stats
        WHERE day = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return MouseDayStats() }
        defer { sqlite3_finalize(stmt) }
        _ = day.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return MouseDayStats() }
        return MouseDayStats(
            clicksLeft: Int(sqlite3_column_int(stmt, 0)),
            clicksRight: Int(sqlite3_column_int(stmt, 1)),
            clicksMiddle: Int(sqlite3_column_int(stmt, 2)),
            clicksForward: Int(sqlite3_column_int(stmt, 3)),
            clicksBack: Int(sqlite3_column_int(stmt, 4)),
            clicksOther: Int(sqlite3_column_int(stmt, 5)),
            clicksDouble: Int(sqlite3_column_int(stmt, 6)),
            scrollUp: Int(sqlite3_column_int(stmt, 7)),
            scrollDown: Int(sqlite3_column_int(stmt, 8)),
            distancePx: Int(sqlite3_column_int64(stmt, 9))
        )
    }

    func mouseHistory(from: String, to: String) -> [(day: String, stats: MouseDayStats)] {
        let sql = """
        SELECT day, clicks_left, clicks_right, clicks_middle, clicks_forward, clicks_back, clicks_other,
               clicks_double, scroll_up, scroll_down, distance_px
        FROM daily_mouse_stats
        WHERE day >= ? AND day <= ?
        ORDER BY day ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        _ = from.withCString { sqlite3_bind_text(stmt, 1, $0, -1, SQLITE_TRANSIENT) }
        _ = to.withCString { sqlite3_bind_text(stmt, 2, $0, -1, SQLITE_TRANSIENT) }

        var rows: [(day: String, stats: MouseDayStats)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let dayPtr = sqlite3_column_text(stmt, 0) else { continue }
            let day = String(cString: dayPtr)
            let stats = MouseDayStats(
                clicksLeft: Int(sqlite3_column_int(stmt, 1)),
                clicksRight: Int(sqlite3_column_int(stmt, 2)),
                clicksMiddle: Int(sqlite3_column_int(stmt, 3)),
                clicksForward: Int(sqlite3_column_int(stmt, 4)),
                clicksBack: Int(sqlite3_column_int(stmt, 5)),
                clicksOther: Int(sqlite3_column_int(stmt, 6)),
                clicksDouble: Int(sqlite3_column_int(stmt, 7)),
                scrollUp: Int(sqlite3_column_int(stmt, 8)),
                scrollDown: Int(sqlite3_column_int(stmt, 9)),
                distancePx: Int(sqlite3_column_int64(stmt, 10))
            )
            rows.append((day, stats))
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
