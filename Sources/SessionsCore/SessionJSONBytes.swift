import Foundation

struct SessionJSONBytes {
    struct Member {
        var key: Range<Int>
        var value: Range<Int>
    }

    let bytes: [UInt8]

    init(_ data: Data) { bytes = [UInt8](data) }

    func document() -> [Member]? {
        guard let (members, end) = object(at: afterSpace(0)), afterSpace(end) == bytes.count else { return nil }
        return members
    }

    func object(at start: Int) -> (members: [Member], end: Int)? {
        guard byte(start) == Self.openObject else { return nil }
        var members: [Member] = []
        var at = afterSpace(start + 1)
        if byte(at) == Self.closeObject { return (members, at + 1) }
        while true {
            guard byte(at) == Self.quote, let keyEnd = end(ofValueAt: at) else { return nil }
            let colon = afterSpace(keyEnd)
            guard byte(colon) == Self.colon else { return nil }
            let valueStart = afterSpace(colon + 1)
            guard let valueEnd = end(ofValueAt: valueStart) else { return nil }
            members.append(Member(key: at..<keyEnd, value: valueStart..<valueEnd))
            let next = afterSpace(valueEnd)
            if byte(next) == Self.closeObject { return (members, next + 1) }
            guard byte(next) == Self.comma else { return nil }
            at = afterSpace(next + 1)
        }
    }

    func array(at start: Int) -> [Range<Int>]? {
        guard byte(start) == Self.openArray else { return nil }
        var elements: [Range<Int>] = []
        var at = afterSpace(start + 1)
        if byte(at) == Self.closeArray { return elements }
        while true {
            guard let elementEnd = end(ofValueAt: at) else { return nil }
            elements.append(at..<elementEnd)
            let next = afterSpace(elementEnd)
            if byte(next) == Self.closeArray { return elements }
            guard byte(next) == Self.comma else { return nil }
            at = afterSpace(next + 1)
        }
    }

    func member(_ name: String, in members: [Member]) -> Range<Int>? {
        members.first { isKey($0, name) }?.value
    }

    func isKey(_ member: Member, _ name: String) -> Bool {
        bytes[member.key].dropFirst().dropLast().elementsEqual(name.utf8)
    }

    func isTrue(_ range: Range<Int>?) -> Bool {
        range.map { bytes[$0].elementsEqual("true".utf8) } ?? false
    }

    func joined(_ members: [Member], replacing name: String, with value: [UInt8]?) -> Data {
        var parts: [[UInt8]] = []
        for member in members {
            if !isKey(member, name) {
                parts.append(bytes[member.key] + [Self.colon] + bytes[member.value])
            } else if let value {
                parts.append(bytes[member.key] + [Self.colon] + value)
            }
        }
        return Data([Self.openObject] + parts.joined(separator: [Self.comma]) + [Self.closeObject])
    }

    func list(_ elements: [Range<Int>]) -> [UInt8] {
        [Self.openArray] + elements.map { bytes[$0] }.joined(separator: [Self.comma]) + [Self.closeArray]
    }

    private func byte(_ at: Int) -> UInt8? { at < bytes.count ? bytes[at] : nil }

    private func afterSpace(_ start: Int) -> Int {
        var at = start
        while at < bytes.count, Self.spaces.contains(bytes[at]) { at += 1 }
        return at
    }

    private func end(ofValueAt start: Int) -> Int? {
        switch byte(start) {
        case nil: return nil
        case Self.quote: return end(ofStringAt: start)
        case Self.openObject, Self.openArray: return end(ofContainerAt: start)
        default:
            var at = start
            while at < bytes.count, !Self.scalarEnds.contains(bytes[at]) { at += 1 }
            return at > start ? at : nil
        }
    }

    private func end(ofStringAt start: Int) -> Int? {
        var at = start + 1
        while at < bytes.count {
            switch bytes[at] {
            case Self.quote: return at + 1
            case Self.backslash: at += 2
            default: at += 1
            }
        }
        return nil
    }

    private func end(ofContainerAt start: Int) -> Int? {
        var closers: [UInt8] = []
        var at = start
        while at < bytes.count {
            switch bytes[at] {
            case Self.quote:
                guard let stringEnd = end(ofStringAt: at) else { return nil }
                at = stringEnd
                continue
            case Self.openObject: closers.append(Self.closeObject)
            case Self.openArray: closers.append(Self.closeArray)
            case Self.closeObject, Self.closeArray:
                guard closers.popLast() == bytes[at] else { return nil }
                if closers.isEmpty { return at + 1 }
            default: break
            }
            at += 1
        }
        return nil
    }

    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")
    private static let colon = UInt8(ascii: ":")
    private static let comma = UInt8(ascii: ",")
    private static let openObject = UInt8(ascii: "{")
    private static let closeObject = UInt8(ascii: "}")
    private static let openArray = UInt8(ascii: "[")
    private static let closeArray = UInt8(ascii: "]")
    private static let spaces: [UInt8] = [0x20, 0x09, 0x0A, 0x0D]
    private static let scalarEnds: [UInt8] = spaces + [comma, closeObject, closeArray]
}
