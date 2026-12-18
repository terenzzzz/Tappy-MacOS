import Foundation

/// Absolute or delta mouse aggregates for one calendar day (matches backend heartbeat `mouse`).
struct MouseDayStats: Equatable {
    var clicksLeft: Int = 0
    var clicksRight: Int = 0
    var clicksMiddle: Int = 0
    var clicksForward: Int = 0
    var clicksBack: Int = 0
    var clicksOther: Int = 0
    /// Left-button double-click count (one double-click gesture = 1). Not part of `clicksTotal`.
    var clicksDouble: Int = 0
    var scrollUp: Int = 0
    var scrollDown: Int = 0
    var distancePx: Int = 0

    var clicksTotal: Int {
        clicksLeft + clicksRight + clicksMiddle + clicksForward + clicksBack + clicksOther
    }
    var scrollTotal: Int { scrollUp + scrollDown }
    var hasActivity: Bool { clicksTotal > 0 || clicksDouble > 0 || scrollTotal > 0 || distancePx > 0 }

    mutating func add(_ other: MouseDayStats) {
        clicksLeft += other.clicksLeft
        clicksRight += other.clicksRight
        clicksMiddle += other.clicksMiddle
        clicksForward += other.clicksForward
        clicksBack += other.clicksBack
        clicksOther += other.clicksOther
        clicksDouble += other.clicksDouble
        scrollUp += other.scrollUp
        scrollDown += other.scrollDown
        distancePx += other.distancePx
    }

    func asHeartbeatDictionary() -> [String: Any] {
        [
            "clicks": [
                "left": clicksLeft,
                "right": clicksRight,
                "middle": clicksMiddle,
                "forward": clicksForward,
                "back": clicksBack,
                "other": clicksOther,
                "double": clicksDouble
            ],
            "scroll": [
                "up": scrollUp,
                "down": scrollDown
            ],
            "distancePx": distancePx
        ]
    }

    func asAPIDictionary() -> [String: Any] {
        [
            "clicks": [
                "left": clicksLeft,
                "right": clicksRight,
                "middle": clicksMiddle,
                "forward": clicksForward,
                "back": clicksBack,
                "other": clicksOther,
                "double": clicksDouble,
                "total": clicksTotal
            ],
            "scroll": [
                "up": scrollUp,
                "down": scrollDown,
                "total": scrollTotal
            ],
            "distancePx": distancePx
        ]
    }
}
