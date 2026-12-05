import Foundation

/// One authenticated batch starts with BEGIN on this monotonic clock. Keep a
/// margin under Passport's 1.8-second parser budget after iOS suspension.
enum BLEFrameWindow {
    struct Write {
        let code: UInt8
        let batchStartedAt: TimeInterval
    }

    static func shouldContinue(started: TimeInterval, now: TimeInterval) -> Bool {
        let age = now - started
        return age >= 0 && age < 1.45
    }

    static func isRecent(created: TimeInterval, now: TimeInterval) -> Bool {
        let age = now - created
        return age >= 0 && age < 3
    }

    static func isExpiredContinuation(_ write: Write, now: TimeInterval) -> Bool {
        switch write.code {
        case 0x72, 0x73, 0x75, 0x76, 0x77:
            return now - write.batchStartedAt >= 1.45
        default:
            return false
        }
    }
}
