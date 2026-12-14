import Foundation

final class KeyCountStore {
    private let db = Database()
    private let queue = DispatchQueue(label: "com.tappy.store", qos: .utility)
    private var buffer: [Int: Int] = [:]
    private var comboBuffer: [String: (name: String, count: Int)] = [:]
    private var bufferDay: String = KeyCountStore.todayString()
    private var flushTimer: DispatchSourceTimer?

    private(set) var todayTotal: Int = 0
    var onTodayTotalChange: ((Int) -> Void)?

    init() {
        let day = Self.todayString()
        let total = queue.sync { db.total(for: day) }
        todayTotal = total
        startFlushTimer()
    }

    func record(keyCode: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            let day = Self.todayString()
            if day != self.bufferDay {
                self.flushLocked()
                self.bufferDay = day
                let total = self.db.total(for: day)
                DispatchQueue.main.async {
                    self.todayTotal = total
                    self.onTodayTotalChange?(total)
                }
            }
            self.buffer[keyCode, default: 0] += 1
            DispatchQueue.main.async {
                self.todayTotal += 1
                self.onTodayTotalChange?(self.todayTotal)
            }
        }
    }

    func recordCombo(id: String, name: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let day = Self.todayString()
            if day != self.bufferDay {
                self.flushLocked()
                self.bufferDay = day
            }
            if let existing = self.comboBuffer[id] {
                self.comboBuffer[id] = (name: name, count: existing.count + 1)
            } else {
                self.comboBuffer[id] = (name: name, count: 1)
            }
        }
    }

    func flush() {
        queue.sync { flushLocked() }
    }

    func snapshotTodayTotal() -> Int {
        queue.sync {
            flushLocked()
            let day = Self.todayString()
            let total = db.total(for: day)
            DispatchQueue.main.async {
                self.todayTotal = total
                self.onTodayTotalChange?(total)
            }
            return total
        }
    }

    func summary(day: String, top: Int = 10) -> (total: Int, top: [(keyCode: Int, keyName: String, count: Int)]) {
        queue.sync {
            flushLocked()
            let counts = db.counts(for: day)
            let total = counts.reduce(0) { $0 + $1.count }
            return (total, Array(counts.prefix(top)))
        }
    }

    func counts(day: String) -> [(keyCode: Int, keyName: String, count: Int)] {
        queue.sync {
            flushLocked()
            return db.counts(for: day)
        }
    }

    func comboCounts(day: String) -> [(comboId: String, comboName: String, count: Int)] {
        queue.sync {
            flushLocked()
            return db.comboCounts(for: day)
        }
    }

    func history(from: String, to: String) -> [(day: String, total: Int)] {
        queue.sync {
            flushLocked()
            return db.dailyTotals(from: from, to: to)
        }
    }

    func keyHistory(keyCode: Int, from: String, to: String) -> [(day: String, count: Int)] {
        queue.sync {
            flushLocked()
            return db.keyHistory(keyCode: keyCode, from: from, to: to)
        }
    }

    private func startFlushTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            self?.flushLocked()
        }
        timer.resume()
        flushTimer = timer
    }

    private func flushLocked() {
        dispatchPrecondition(condition: .onQueue(queue))
        let day = bufferDay
        if !buffer.isEmpty {
            let items = buffer.map { (keyCode: $0.key, keyName: KeyNames.name(for: $0.key), count: $0.value) }
            buffer.removeAll(keepingCapacity: true)
            db.applyUpserts(day: day, counts: items)
        }
        if !comboBuffer.isEmpty {
            let combos = comboBuffer.map {
                (comboId: $0.key, comboName: $0.value.name, count: $0.value.count)
            }
            comboBuffer.removeAll(keepingCapacity: true)
            db.applyComboUpserts(day: day, counts: combos)
        }
    }

    static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
