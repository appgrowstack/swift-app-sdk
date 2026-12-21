import Foundation

public enum AppGrowStackSDK {
    public static let name = "swift-appgrowstack"
    public static let version = "0.29.0"
}

public struct AppGrowStackSegmentMembership: Sendable, Hashable, Codable {
    public var ids: Set<String>
    public var priceTier: String?
    public var priceExperiment: AppGrowStackPriceExperiment?
    public var fetchedAt: Date

    public init(ids: Set<String>, priceTier: String? = nil, priceExperiment: AppGrowStackPriceExperiment? = nil, fetchedAt: Date) {
        self.ids = ids
        self.priceTier = priceTier
        self.priceExperiment = priceExperiment
        self.fetchedAt = fetchedAt
    }
}

public protocol AppGrowStackSegmentStore: Sendable {
    var membership: AppGrowStackSegmentMembership? { get nonmutating set }
}

public struct UserDefaultsAppGrowStackSegmentStore: AppGrowStackSegmentStore, @unchecked Sendable {
    private let defaults: UserDefaults
    public static let key = "appgrowstack.segments"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var membership: AppGrowStackSegmentMembership? {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(AppGrowStackSegmentMembership.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key) }
    }
}

public final class MemoryAppGrowStackSegmentStore: AppGrowStackSegmentStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppGrowStackSegmentMembership?

    public init(membership: AppGrowStackSegmentMembership? = nil) { stored = membership }

    public var membership: AppGrowStackSegmentMembership? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

extension AppGrowStack {
    public static let segmentsMaxAge: TimeInterval = 3600

    public var segments: Set<String> { segmentStore.membership?.ids ?? [] }

    public var priceTier: String? { segmentStore.membership?.priceTier }

    @discardableResult
    public func refreshSegments(force: Bool = false, assignment: AppGrowStackAssignment? = nil, storefront: String? = nil) async -> Bool {
        let now = clock.now()
        if !force, let saved = segmentStore.membership, now.timeIntervalSince(saved.fetchedAt) < Self.segmentsMaxAge,
           now >= saved.fetchedAt { return false }
        var request = request("GET", "/v1/people/me/segments", sdk: AppGrowStackSDK.name, version: AppGrowStackSDK.version)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        if let assignment { request.setValue(assignment.header, forHTTPHeaderField: "AppGrowStack-Assignment") }
        if let country = storefront.flatMap(AppGrowStackStorefront.alpha2) { request.setValue(country, forHTTPHeaderField: "AppGrowStack-Storefront") }
        guard let (data, response) = try? await send(request), AppGrowStackAnswer(status: response.statusCode) == .accepted,
              let answer = Self.segmentsAnswer(data) else { return false }
        segmentStore.membership = AppGrowStackSegmentMembership(ids: answer.ids, priceTier: answer.priceTier,
                                                                priceExperiment: answer.priceExperiment, fetchedAt: clock.now())
        return true
    }

    static func segmentsAnswer(_ data: Data) -> (ids: Set<String>, priceTier: String?, priceExperiment: AppGrowStackPriceExperiment?)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["segments"] as? [Any] else { return nil }
        var ids: Set<String> = []
        for item in items {
            if let id = item as? String { ids.insert(id) }
            else if let id = (item as? [String: Any])?["id"] as? String { ids.insert(id) }
        }
        let tier = (object["price_tier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (ids, tier, tier == nil ? nil : AppGrowStackPriceExperiment(object["price_experiment"]))
    }
}

public struct AppGrowStackAssignment: Sendable, Hashable {
    public let source: String
    public let id: String

    public init(source: String, id: String) {
        self.source = source
        self.id = id
    }

    var header: String { "\(source):\(id)" }
}

public enum AppGrowStackStorefront {
    public static func alpha2(_ code: String) -> String? {
        let upper = code.uppercased()
        if upper.count == 2, upper.allSatisfy({ ("A"..."Z").contains($0) }) { return upper }
        return upper.count == 3 ? alpha3[upper] : nil
    }

    static let alpha3: [String: String] = {
        var out: [String: String] = [:]
        for pair in table.split(separator: " ") where pair.count == 5 {
            out[String(pair.prefix(3))] = String(pair.suffix(2))
        }
        return out
    }()

    private static let table =
        "AFGAF ALAAX ALBAL DZADZ ASMAS ANDAD AGOAO AIAAI ATAAQ ATGAG ARGAR ARMAM ABWAW AUSAU AUTAT AZEAZ " +
        "BHSBS BHRBH BGDBD BRBBB BLRBY BELBE BLZBZ BENBJ BMUBM BTNBT BOLBO BESBQ BIHBA BWABW BVTBV BRABR " +
        "IOTIO BRNBN BGRBG BFABF BDIBI CPVCV KHMKH CMRCM CANCA CYMKY CAFCF TCDTD CHLCL CHNCN CXRCX CCKCC " +
        "COLCO COMKM COGCG CODCD COKCK CRICR CIVCI HRVHR CUBCU CUWCW CYPCY CZECZ DNKDK DJIDJ DMADM DOMDO " +
        "ECUEC EGYEG SLVSV GNQGQ ERIER ESTEE SWZSZ ETHET FLKFK FROFO FJIFJ FINFI FRAFR GUFGF PYFPF ATFTF " +
        "GABGA GMBGM GEOGE DEUDE GHAGH GIBGI GRCGR GRLGL GRDGD GLPGP GUMGU GTMGT GGYGG GINGN GNBGW GUYGY " +
        "HTIHT HMDHM VATVA HNDHN HKGHK HUNHU ISLIS INDIN IDNID IRNIR IRQIQ IRLIE IMNIM ISRIL ITAIT JAMJM " +
        "JPNJP JEYJE JORJO KAZKZ KENKE KIRKI PRKKP KORKR KWTKW KGZKG LAOLA LVALV LBNLB LSOLS LBRLR LBYLY " +
        "LIELI LTULT LUXLU MACMO MDGMG MWIMW MYSMY MDVMV MLIML MLTMT MHLMH MTQMQ MRTMR MUSMU MYTYT MEXMX " +
        "FSMFM MDAMD MCOMC MNGMN MNEME MSRMS MARMA MOZMZ MMRMM NAMNA NRUNR NPLNP NLDNL NCLNC NZLNZ NICNI " +
        "NERNE NGANG NIUNU NFKNF MKDMK MNPMP NORNO OMNOM PAKPK PLWPW PSEPS PANPA PNGPG PRYPY PERPE PHLPH " +
        "PCNPN POLPL PRTPT PRIPR QATQA REURE ROURO RUSRU RWARW BLMBL SHNSH KNAKN LCALC MAFMF SPMPM VCTVC " +
        "WSMWS SMRSM STPST SAUSA SENSN SRBRS SYCSC SLESL SGPSG SXMSX SVKSK SVNSI SLBSB SOMSO ZAFZA SGSGS " +
        "SSDSS ESPES LKALK SDNSD SURSR SJMSJ SWESE CHECH SYRSY TWNTW TJKTJ TZATZ THATH TLSTL TGOTG TKLTK " +
        "TONTO TTOTT TUNTN TURTR TKMTM TCATC TUVTV UGAUG UKRUA AREAE GBRGB USAUS UMIUM URYUY UZBUZ VUTVU " +
        "VENVE VNMVN VGBVG VIRVI WLFWF ESHEH YEMYE ZMBZM ZWEZW XKSXK"
}
