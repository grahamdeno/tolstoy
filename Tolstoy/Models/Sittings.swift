import Foundation
import SwiftUI

/// Strata: each time you sat down with a book (listening or reading), kept per book in `sittings.json` on the phone.
/// Sittings less than ten minutes apart are joined. Drawn as layers coloured by time of day.
struct Sitting: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var start: Date
    var end: Date
    /// Where the sitting ended: the place to go back to.
    var to: ReadingPosition

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

enum TimeOfDay: String, CaseIterable {
    case morning, afternoon, evening, night

    init(_ date: Date, calendar: Calendar = .current) {
        switch calendar.component(.hour, from: date) {
        case 5..<12: self = .morning
        case 12..<17: self = .afternoon
        case 17..<22: self = .evening
        default: self = .night
        }
    }

    var title: String { rawValue.capitalized }

    /// Brightness steps down from morning to night too, so the layers read without colour.
    var rgb: RGB {
        switch self {
        case .morning: return RGB(hex: 0xF0C060)
        case .afternoon: return RGB(hex: 0xE0896F)
        case .evening: return RGB(hex: 0x6F63E8)
        case .night: return RGB(hex: 0x2E2A6B)
        }
    }
}

enum SittingLog {
    /// Joins a new stretch onto the last sitting when they're less than `gap` apart (whatever its length); a stretch
    /// that would start a new sitting needs at least 20 seconds.
    static func adding(_ sittings: [Sitting], start: Date, end: Date, to: ReadingPosition,
                       gap: TimeInterval = 600) -> [Sitting] {
        var all = sittings
        if var last = all.last, start.timeIntervalSince(last.end) < gap, start >= last.start {
            last.end = max(last.end, end)
            last.to = to
            all[all.count - 1] = last
        } else if end.timeIntervalSince(start) >= 20 {
            all.append(Sitting(start: start, end: end, to: to))
        }
        return all
    }

    /// "Tue evening, 42 min"
    static func label(_ s: Sitting) -> String {
        let day = s.start.formatted(.dateTime.weekday(.abbreviated))
        return "\(day) \(TimeOfDay(s.start).rawValue), \(ListeningTime.label(s.duration))"
    }

    /// The part of the day with the most time, for Bound's "Evenings, mostly".
    static func mostlyPart(_ sittings: [Sitting]) -> String? {
        guard !sittings.isEmpty else { return nil }
        var time: [TimeOfDay: TimeInterval] = [:]
        for s in sittings { time[TimeOfDay(s.start), default: 0] += s.duration }
        guard let most = time.max(by: { $0.value < $1.value })?.key else { return nil }
        return most == .night ? "Late nights" : most.rawValue.capitalized + "s"
    }

    /// For VoiceOver: "34 sittings, mostly evenings".
    static func summary(_ sittings: [Sitting]) -> String {
        guard !sittings.isEmpty else { return "No reading sessions yet" }
        var time: [TimeOfDay: TimeInterval] = [:]
        for s in sittings { time[TimeOfDay(s.start), default: 0] += s.duration }
        let most = time.max { $0.value < $1.value }?.key ?? .evening
        return "\(Plural.count(sittings.count, "reading session", "reading sessions")), mostly \(most == .night ? "late at night" : most.rawValue + "s")"
    }
}

/// Bound: a finished book's line "for the next time you read this", and the share card's date setting.
struct BoundNote: Codable, Equatable {
    var note: String = ""
    var hideDates = false
}
