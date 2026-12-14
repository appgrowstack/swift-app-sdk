import Foundation
import MediaCore
import Testing

struct MediaCasesTests {
    static let directory = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases/media")

    static let names: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }()

    struct Case: Decodable {
        struct Device: Decodable {
            let today: String
            let lang: String?
            let country: String?
            let segments: [String]
            let platform: String
            let appearance: MediaAppearance
            let avif: Bool
            let scale: Double
            let display_width: Double?
        }

        struct Expect: Decodable {
            let variant: Int?
            let sha256: String?
        }

        let entry: MediaEntry
        let device: Device
        let expect: Expect
    }

    @Test func thereAreCases() {
        #expect(Self.names.count >= 15)
    }

    @Test(arguments: names)
    func pickCase(_ name: String) throws {
        let c = try JSONDecoder().decode(Case.self, from: Data(contentsOf: Self.directory.appending(path: "\(name).json")))
        let d = c.device
        let device = MediaDevice(today: d.today, lang: d.lang, country: d.country, segments: Set(d.segments), platform: d.platform,
                                 appearance: d.appearance, avif: d.avif, scale: d.scale, displayWidth: d.display_width)
        let pick = MediaPicker.pick(c.entry, device: device)
        #expect(pick?.variant == c.expect.variant)
        #expect(pick?.file.sha256 == c.expect.sha256)
    }
}
