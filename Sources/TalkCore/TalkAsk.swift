import Foundation
import RulesCore

public struct TalkAsk: Sendable, Hashable {
    public struct Past: Sendable, Hashable, Codable {
        public let text: String
        public let cards: [TalkCard]

        public init(text: String, cards: [TalkCard]) {
            self.text = text
            self.cards = cards
        }
    }

    public struct Turn: Sendable, Hashable, Codable {
        public let thread: String
        public let after: String

        public init(thread: String, after: String) {
            self.thread = thread
            self.after = after
        }
    }

    public static let maxTextLength = 1000
    public static let maxShownLength = 1500
    public static let maxNoteLength = 300
    public static let maxPast = 12

    public let task: String
    public let text: String
    public let lang: String
    public let now: Date
    public let timeZone: TimeZone
    public let notes: [String: String]
    public let past: [Past]
    public let turn: Turn?

    public init(task: String, text: String, lang: String, now: Date, timeZone: TimeZone = .current, notes: [String: String] = [:],
                past: [Past] = [], turn: Turn? = nil) {
        self.task = task
        self.text = text
        self.lang = lang
        self.now = now
        self.timeZone = timeZone
        self.notes = notes
        self.past = past
        self.turn = turn
    }

    public var body: JSONValue {
        var input: [String: JSONValue] = [
            "lang": .string(lang),
            "now": .string(localNow),
            "text": .string(Self.cut(text, to: Self.maxTextLength)),
            "notes": .object(notes.filter { !$0.value.isEmpty }.mapValues { .string(Self.cut($0, to: Self.maxNoteLength)) }),
            "past": .array(past.suffix(Self.maxPast).map { past in
                .object([
                    "text": .string(Self.cut(past.text, to: Self.maxTextLength)),
                    "shown": .string(Self.cut(past.cards.map(\.plainText).joined(separator: "\n"), to: Self.maxShownLength)),
                ])
            }),
        ]
        if let turn { input["turn"] = .object(["thread": .string(turn.thread), "after": .string(turn.after)]) }
        return .object(["task": .string(task), "input": .object(input)])
    }

    private var localNow: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let at = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        func digits(_ value: Int?, _ count: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, count - text.count)) + text
        }
        return "\(digits(at.year, 4))-\(digits(at.month, 2))-\(digits(at.day, 2))T\(digits(at.hour, 2)):\(digits(at.minute, 2))"
    }

    private static func cut(_ text: String, to length: Int) -> String {
        guard text.unicodeScalars.count > length else { return text }
        var kept = ""
        var count = 0
        for character in text {
            count += character.unicodeScalars.count
            guard count <= length else { break }
            kept.append(character)
        }
        return kept
    }
}
