import Foundation

/// How converted and still-waiting pages are shown. Waiting pages collapse into one range
/// so a long scan does not become a list of empty rows. This does not change stored data.
enum PageRun: Hashable {
    case converted(PageText)
    case waiting(ClosedRange<Int>)
    case failed(PageText)

    /// `givingUpAfter` matches `ConversionQueue.maxFailuresPerPage`: a page at that many failures stays unconverted.
    /// Pages are assumed to be in index order, as `Book` stores them.
    static func runs(in pages: [PageText], givingUpAfter failures: Int) -> [PageRun] {
        var result: [PageRun] = []
        var waitStart: Int?

        func closeWait(through end: Int) {
            guard let start = waitStart, end >= start else { return }
            result.append(.waiting(start...end))
            waitStart = nil
        }

        for page in pages {
            if page.text != nil {
                closeWait(through: page.index - 1)
                result.append(.converted(page))
            } else if page.failedAttempts >= failures {
                closeWait(through: page.index - 1)
                result.append(.failed(page))
            } else if waitStart == nil {
                waitStart = page.index
            }
        }
        if let last = pages.last {
            closeWait(through: last.index)
        }
        return result
    }
}
