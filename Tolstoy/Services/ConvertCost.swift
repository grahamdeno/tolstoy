import Foundation

/// A rough price for converting pages, shown before anything is sent.
/// Based on Anthropic's list prices (December 2026) and the size of what Tolstoy sends:
/// one page image up to 1568 px (about 1,600 tokens) plus about 300 of instructions, and about 700 tokens of text back.
enum ConvertCost {
    static let inputTokensPerPage = 1_900.0
    static let outputTokensPerPage = 700.0

    /// US dollars per million tokens: (input, output).
    static func prices(for model: TranscriptionModel) -> (input: Double, output: Double) {
        switch model {
        case .accurate: return (2.0, 10.0)      // Sonnet 5.5
        case .economical: return (0.10, 0.50)   // Haiku 5.5, prompts under 100,000 tokens
        }
    }

    static func perPage(_ model: TranscriptionModel) -> Double {
        let p = prices(for: model)
        return (inputTokensPerPage * p.input + outputTokensPerPage * p.output) / 1_000_000
    }

    static func estimate(pages: Int, model: TranscriptionModel) -> Double {
        Double(max(pages, 0)) * perPage(model)
    }

    /// "about $3.40", "less than 10 cents". Rounded up to the next 10 cents so it never reads low.
    static func label(_ dollars: Double) -> String {
        if dollars < 0.10 { return "less than 10 cents" }
        // Round to whole cents first so float noise can't add a dime on an exact amount.
        let cents = (dollars * 100).rounded()
        let rounded = (cents / 10).rounded(.up) / 10
        return String(format: "about $%.2f", rounded)
    }
}
