import ActivityKit
import Foundation

/// Bedside and converting progress on the Lock Screen, in StandBy and the Dynamic Island. Updated by the app only,
/// on the phone (no push updates). Opt-in in Settings, because others can see the Lock Screen.
struct TolstoyActivityAttributes: ActivityAttributes {
    enum Mode: String, Codable, Hashable {
        case listening, converting
    }

    struct ContentState: Codable, Hashable {
        var mode: Mode
        /// Listening: the sentence being read. Converting: empty.
        var sentence: String = ""
        var place: String = ""
        var playing: Bool = false
        /// When the sleep timer ends, if one is on.
        var timerEnd: Date?
        /// Late at night the text dims to a deep red.
        var late: Bool = false
        var done: Int = 0
        var total: Int = 0
    }

    var bookID: UUID
    var title: String
}
