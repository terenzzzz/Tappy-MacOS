import Foundation

final class KeyCountStore {
    private let db = Database()
    private let queue = DispatchQueue(label: "com.tappy.store", qos: .utility)
    private var buffer: [Int: Int] = [:]
    private var comboBuffer: [String: (name: String, count: Int)] = [:]
    private var mouseBuffer = MouseDayStats()
    private var bufferDay: String = KeyCountStore.todayString()
    private var flushTimer: DispatchSourceTimer?

    private(set) var todayTotal: Int = 0
    private(set) var todayMouseClicks: Int = 0
    private(set) var todayMouseScroll: Int = 0
    private(set) var todayMouseDouble: Int = 0
    var onTodayTotalChange: ((Int) -> Void)?
    /// clicks, scroll, double
    var onTodayMouseChange: ((Int, Int, Int) -> Void)?

    init() {
        let day = Self.todayString()
        let loaded = queue.sync { () -> (Int, MouseDayStats) in
            (db.total(for: day), db.mouseStats(for: day))
        }
        todayTotal = loaded.0
        todayMouseClicks = loaded.1.clicksTotal
        todayMouseScroll = loaded.1.scrollTotal
        todayMouseDouble = loaded.1.clicksDouble
        startFlushTimer()
    }

    func record(keyCode: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.rollDayIfNeededLocked()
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
            self.rollDayIfNeededLocked()
            if let existing = self.comboBuffer[id] {
                self.comboBuffer[id] = (name: name, count: existing.count + 1)
            } else {
                self.comboBuffer[id] = (name: name, count: 1)
            }
        }
    }

    func recordMouseClick(button: MouseClickButton) {
        queue.async { [weak self] in
            guard let self else { return }
            self.rollDayIfNeededLocked()
            switch button {
            case .left: self.mouseBuffer.clicksLeft += 1
            case .right: self.mouseBuffer.clicksRight += 1
            case .middle: self.mouseBuffer.clicksMiddle += 1
            case .forward: self.mouseBuffer.clicksForward += 1
            case .back: self.mouseBuffer.clicksBack += 1
            case .other: self.mouseBuffer.clicksOther += 1
            }
            DispatchQueue.main.async {
                self.todayMouseClicks += 1
                self.onTodayMouseChange?(self.todayMouseClicks, self.todayMouseScroll, self.todayMouseDouble)
            }
        }
    }

    /// Left-button double-click gesture (does not affect `todayMouseClicks` / clicks.total).
    func recordMouseDoubleClick() {
        queue.async { [weak self] in
            guard let self else { return }
            self.rollDayIfNeededLocked()
            self.mouseBuffer.clicksDouble += 1
            DispatchQueue.main.async {
                self.todayMouseDouble += 1
                self.onTodayMouseChange?(self.todayMouseClicks, self.todayMouseScroll, self.todayMouseDouble)
            }
        }
    }

    func recordMouseScroll(up: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.rollDayIfNeededLocked()
            if up {
                self.mouseBuffer.scrollUp += 1
            } else {
                self.mouseBuffer.scrollDown += 1
            }
            DispatchQueue.main.async {
                self.todayMouseScroll += 1
                self.onTodayMouseChange?(self.todayMouseClicks, self.todayMouseScroll, self.todayMouseDouble)
            }
        }
    }

    func recordMouseDistance(pixels: Int) {
        guard pixels > 0 else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.rollDayIfNeededLocked()
            self.mouseBuffer.distancePx += pixels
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
            let mouse = db.mouseStats(for: day)
            DispatchQueue.main.async {
                self.todayTotal = total
                self.todayMouseClicks = mouse.clicksTotal
                self.todayMouseScroll = mouse.scrollTotal
                self.todayMouseDouble = mouse.clicksDouble
                self.onTodayTotalChange?(total)
                self.onTodayMouseChange?(mouse.clicksTotal, mouse.scrollTotal, mouse.clicksDouble)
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

    func mouseStats(day: String) -> MouseDayStats {
        queue.sync {
            flushLocked()
            return db.mouseStats(for: day)
        }
    }

    func history(from: String, to: String) -> [(day: String, total: Int)] {
        queue.sync {
            flushLocked()
            return db.dailyTotals(from: from, to: to)
        }
    }

    func mouseHistory(from: String, to: String) -> [(day: String, stats: MouseDayStats)] {
        queue.sync {
            flushLocked()
            return db.mouseHistory(from: from, to: to)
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

    private func rollDayIfNeededLocked() {
        dispatchPrecondition(condition: .onQueue(queue))
        let day = Self.todayString()
        guard day != bufferDay else { return }
        flushLocked()
        bufferDay = day
        let total = db.total(for: day)
        let mouse = db.mouseStats(for: day)
        DispatchQueue.main.async {
            self.todayTotal = total
            self.todayMouseClicks = mouse.clicksTotal
            self.todayMouseScroll = mouse.scrollTotal
            self.todayMouseDouble = mouse.clicksDouble
            self.onTodayTotalChange?(total)
            self.onTodayMouseChange?(mouse.clicksTotal, mouse.scrollTotal, mouse.clicksDouble)
        }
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
        if mouseBuffer.hasActivity {
            let delta = mouseBuffer
            mouseBuffer = MouseDayStats()
            db.applyMouseUpsert(day: day, delta: delta)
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

enum MouseClickButton {
    case left
    case right
    case middle
    case forward
    case back
    case other
}
