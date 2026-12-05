import Foundation

public enum SessionReplayFrameKind: String, Sendable, Codable, Equatable {
    case image
    case same
    case blank
}

public struct SessionReplayFrame: Sendable, Equatable, Codable {
    public var t: Int
    public var kind: SessionReplayFrameKind
    public var mime: String?
    public var offset: Int?
    public var length: Int?
    public var w: Int
    public var h: Int
    public var masked: Bool
    public var reason: SessionBlankReason?

    public init(t: Int, kind: SessionReplayFrameKind, mime: String? = nil, offset: Int? = nil, length: Int? = nil,
                w: Int, h: Int, masked: Bool, reason: SessionBlankReason? = nil) {
        self.t = t
        self.kind = kind
        self.mime = mime
        self.offset = offset
        self.length = length
        self.w = w
        self.h = h
        self.masked = masked
        self.reason = reason
    }

    var isWellFormed: Bool {
        guard w >= 1, h >= 1, w <= 4096, h <= 4096, t >= 0 else { return false }
        switch kind {
        case .image:
            guard let mime, let offset, let length else { return false }
            return ["image/jpeg", "image/webp"].contains(mime) && offset >= 0 && length >= 1 && reason == nil
        case .same:
            return mime == nil && offset == nil && length == nil && reason == nil
        case .blank:
            return mime == nil && offset == nil && length == nil && reason != nil
        }
    }
}

public struct SessionReplaySegmentHeader: Sendable, Equatable, Codable {
    public var sessionID: String
    public var seq: Int
    public var tFrom: Int
    public var tTo: Int
    public var frames: [SessionReplayFrame]

    public init(sessionID: String, seq: Int, tFrom: Int, tTo: Int, frames: [SessionReplayFrame]) {
        self.sessionID = sessionID
        self.seq = seq
        self.tFrom = tFrom
        self.tTo = tTo
        self.frames = frames
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case seq
        case tFrom = "t_from"
        case tTo = "t_to"
        case frames
    }
}

public struct SessionReplaySegment: Sendable, Equatable {
    public static let magic = Data("AGSR".utf8)
    public static let version: UInt8 = 1
    public static let maxBytes = 1024 * 1024

    public var header: SessionReplaySegmentHeader
    public var images: [Data]

    public init(header: SessionReplaySegmentHeader, images: [Data]) {
        self.header = header
        self.images = images
    }

    public enum DecodeError: String, Error, Sendable {
        case badMagic = "bad_magic"
        case badVersion = "bad_version"
        case badLength = "bad_length"
        case badHeader = "bad_header"
        case badFrameRange = "bad_frame_range"
    }

    public func encoded() throws -> Data {
        var header = header
        var offset = 0
        var index = 0
        for i in header.frames.indices where header.frames[i].kind == .image {
            let length = index < images.count ? images[index].count : 0
            header.frames[i].offset = offset
            header.frames[i].length = length
            offset += length
            index += 1
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let json = try encoder.encode(header)
        var out = Data()
        out.reserveCapacity(9 + json.count + offset)
        out.append(Self.magic)
        out.append(Self.version)
        let length = UInt32(json.count)
        out.append(contentsOf: [UInt8(length >> 24 & 0xff), UInt8(length >> 16 & 0xff), UInt8(length >> 8 & 0xff), UInt8(length & 0xff)])
        out.append(json)
        for image in images.prefix(index) { out.append(image) }
        return out
    }

    public static func decode(_ data: Data) throws(DecodeError) -> SessionReplaySegment {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, Data(bytes[0..<4]) == magic else { throw .badMagic }
        guard bytes.count >= 5, bytes[4] == version else { throw .badVersion }
        guard bytes.count >= 9 else { throw .badLength }
        let length = Int(bytes[5]) << 24 | Int(bytes[6]) << 16 | Int(bytes[7]) << 8 | Int(bytes[8])
        guard 9 + length <= bytes.count else { throw .badLength }
        let header: SessionReplaySegmentHeader
        do {
            header = try JSONDecoder().decode(SessionReplaySegmentHeader.self, from: Data(bytes[9..<(9 + length)]))
        } catch {
            throw .badHeader
        }
        guard !header.frames.isEmpty, header.frames.count <= 600, header.seq >= 0, header.tFrom >= 0, header.tTo >= 0,
              header.frames.allSatisfy(\.isWellFormed) else { throw .badHeader }
        let body = Array(bytes[(9 + length)...])
        var images: [Data] = []
        for frame in header.frames where frame.kind == .image {
            let offset = frame.offset ?? 0
            let size = frame.length ?? 0
            guard offset + size <= body.count else { throw .badFrameRange }
            images.append(Data(body[offset..<(offset + size)]))
        }
        return SessionReplaySegment(header: header, images: images)
    }
}
