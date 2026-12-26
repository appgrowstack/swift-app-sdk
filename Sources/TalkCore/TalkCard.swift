import Foundation
import RulesCore

public enum TalkCard: Sendable, Hashable, Codable {
    case reflect(TalkReflection)
    case lines(TalkLines)
    case steps(TalkSteps)
    case options(TalkOptions)
    case tip(String)
    case plan(TalkPlan)
    case summary([TalkSummaryRow])
    case ask(TalkQuestion)
    case help(TalkHelp)
}

public struct TalkReflection: Sendable, Hashable, Codable {
    public let text: String
    public let quote: String?

    public init(text: String, quote: String? = nil) {
        self.text = text
        self.quote = quote
    }
}

public struct TalkLines: Sendable, Hashable, Codable {
    public struct Line: Sendable, Hashable, Codable {
        public let when: String
        public let line: String

        public init(when: String, line: String) {
            self.when = when
            self.line = line
        }
    }

    public let title: String
    public let items: [Line]

    public init(title: String, items: [Line]) {
        self.title = title
        self.items = items
    }
}

public struct TalkSteps: Sendable, Hashable, Codable {
    public let title: String
    public let items: [String]

    public init(title: String, items: [String]) {
        self.title = title
        self.items = items
    }
}

public struct TalkOptions: Sendable, Hashable, Codable {
    public struct Option: Sendable, Hashable, Codable {
        public let label: String
        public let why: String

        public init(label: String, why: String) {
            self.label = label
            self.why = why
        }
    }

    public let prompt: String
    public let items: [Option]

    public init(prompt: String, items: [Option]) {
        self.prompt = prompt
        self.items = items
    }
}

public struct TalkPlan: Sendable, Hashable, Codable {
    public let action: String
    public let date: String?
    public let time: String?

    public init(action: String, date: String? = nil, time: String? = nil) {
        self.action = action
        self.date = date
        self.time = time
    }
}

public struct TalkSummaryRow: Sendable, Hashable, Codable {
    public let row: String
    public let label: String
    public let text: String

    public init(row: String, label: String, text: String) {
        self.row = row
        self.label = label
        self.text = text
    }
}

public struct TalkQuestion: Sendable, Hashable, Codable {
    public let prompt: String
    public let answers: [String]

    public init(prompt: String, answers: [String]) {
        self.prompt = prompt
        self.answers = answers
    }
}

public struct TalkHelp: Sendable, Hashable, Codable {
    public struct Link: Sendable, Hashable, Codable {
        public let label: String
        public let url: URL

        public init(label: String, url: URL) {
            self.label = label
            self.url = url
        }
    }

    public let title: String
    public let text: String
    public let links: [Link]

    public init(title: String, text: String, links: [Link]) {
        self.title = title
        self.text = text
        self.links = links
    }
}

extension TalkCard {
    init?(component: [String: JSONValue]) {
        guard let card = Self.read(component) else { return nil }
        self = card
    }

    static func added(by operation: JSONValue) -> TalkCard? {
        let body = operation.object?["createSurface"]?.object ?? operation.object?["updateComponents"]?.object
        return body?["components"]?.array?.compactMap(\.object).first { $0["id"]?.string != "root" }.flatMap(TalkCard.init(component:))
    }

    private static func read(_ card: [String: JSONValue]) -> TalkCard? {
        switch card["component"]?.string {
        case "Reflect": card["text"]?.string.map { .reflect(TalkReflection(text: $0, quote: card["quote"]?.string)) }
        case "Lines": titled(card) { .lines(TalkLines(title: $0, items: $1)) } item: { pair($0, "when", "line").map(TalkLines.Line.init(when:line:)) }
        case "Steps": titled(card) { .steps(TalkSteps(title: $0, items: $1)) } item: { $0.string }
        case "Options": titled(card, "prompt") { .options(TalkOptions(prompt: $0, items: $1)) } item: { pair($0, "label", "why").map(TalkOptions.Option.init(label:why:)) }
        case "Tip": card["text"]?.string.map { .tip($0) }
        case "Plan": card["do"]?.string.map { .plan(TalkPlan(action: $0, date: card["date"]?.string, time: card["time"]?.string)) }
        case "Summary": every(card["items"]) { row($0) }.map { .summary($0) }
        case "Ask": card["prompt"]?.string.flatMap { prompt in every(card["answers"]) { $0.string }.map { .ask(TalkQuestion(prompt: prompt, answers: $0)) } }
        case "Help": help(card)
        default: nil
        }
    }

    private static func titled<Item>(_ card: [String: JSONValue], _ key: String = "title", _ make: (String, [Item]) -> TalkCard,
                                     item: (JSONValue) -> Item?) -> TalkCard? {
        guard let title = card[key]?.string, let items = every(card["items"], item) else { return nil }
        return make(title, items)
    }

    private static func every<Item>(_ list: JSONValue?, _ read: (JSONValue) -> Item?) -> [Item]? {
        guard let list = list?.array, !list.isEmpty else { return nil }
        let items = list.compactMap(read)
        return items.count == list.count ? items : nil
    }

    private static func pair(_ item: JSONValue, _ first: String, _ second: String) -> (String, String)? {
        guard let a = item.object?[first]?.string, let b = item.object?[second]?.string else { return nil }
        return (a, b)
    }

    private static func row(_ item: JSONValue) -> TalkSummaryRow? {
        guard let name = item.object?["row"]?.string, let (label, text) = pair(item, "label", "text") else { return nil }
        return TalkSummaryRow(row: name, label: label, text: text)
    }

    private static func help(_ card: [String: JSONValue]) -> TalkCard? {
        guard let title = card["title"]?.string, let text = card["text"]?.string else { return nil }
        let links = (card["links"]?.array ?? []).compactMap { link in
            pair(link, "label", "url").flatMap { label, url in URL(string: url).map { TalkHelp.Link(label: label, url: $0) } }
        }
        return .help(TalkHelp(title: title, text: text, links: links))
    }

    public var plainText: String {
        switch self {
        case .reflect(let card): card.text
        case .lines(let card): ([card.title] + card.items.map { "\($0.when): \($0.line)" }).joined(separator: "\n")
        case .steps(let card): ([card.title] + card.items).joined(separator: "\n")
        case .options(let card): ([card.prompt] + card.items.map { "\($0.label): \($0.why)" }).joined(separator: "\n")
        case .tip(let text): text
        case .plan(let card): [card.action, card.date, card.time].compactMap(\.self).joined(separator: " ")
        case .summary(let rows): rows.map { "\($0.label): \($0.text)" }.joined(separator: "\n")
        case .ask(let card): ([card.prompt] + card.answers).joined(separator: "\n")
        case .help(let card): card.title
        }
    }
}
