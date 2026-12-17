import Foundation

struct IdleLockPause {
    static let length: TimeInterval = 10 * 60

    private var until: Date?

    mutating func start(at now: Date = Date()) {
        until = now.addingTimeInterval(Self.length)
    }

    mutating func end() {
        until = nil
    }

    func holds(at now: Date = Date()) -> Bool {
        until.map { now < $0 } ?? false
    }
}
