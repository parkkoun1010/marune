import CryptoKit
import Foundation

enum EventKitSnapshotNormalizer {
    static func availability(from rawValue: String) -> ScheduleAvailability {
        switch CalendarImportValueValidator.trimmed(rawValue) {
        case "busy": .busy
        case "free": .free
        case "tentative": .tentative
        case "unavailable": .unavailable
        default: .unknown
        }
    }

    static func status(from rawValue: String) -> String {
        switch CalendarImportValueValidator.trimmed(rawValue) {
        case "none", "confirmed", "tentative", "canceled":
            CalendarImportValueValidator.trimmed(rawValue)
        default:
            "unknown"
        }
    }
}

enum CanonicalCalendarHash {
    static func sha256(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return SHA256.hash(data: data).reduce(into: "") { result, byte in
            result.append(Character(UnicodeScalar(digits[Int(byte >> 4)])))
            result.append(Character(UnicodeScalar(digits[Int(byte & 0x0f)])))
        }
    }
}
