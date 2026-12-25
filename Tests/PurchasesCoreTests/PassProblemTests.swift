import PurchasesCore
import Testing

struct PassProblemTests {
    private func catalog(knowing products: Set<String>) -> PurchaseCatalog {
        func pass(_ id: String) -> PurchaseCatalogPackage {
            .init(id: id, plan: .pass, ios: id, passLength: products.contains(id) ? PurchasePeriod(unit: .day, value: 30) : nil)
        }
        return PurchaseCatalog(offerings: ["default": [
            .init(id: "annual", plan: .annual, ios: "annual"), pass("pass_30d"), pass("pass_90d"),
            .init(id: "pass_android", plan: .pass, android: PurchaseAndroidProduct(product: "pass_android")),
        ]])
    }

    @Test func `a pass without a length is named`() throws {
        let problem = try #require(catalog(knowing: ["pass_30d"]).passProblem(readsPassLengths: true))
        #expect(problem.contains("end: pass_90d."))
        #expect(catalog(knowing: ["pass_30d", "pass_90d"]).passProblem(readsPassLengths: true) == nil)
    }

    @Test func `every pass is named when the store does not read lengths`() throws {
        let known = catalog(knowing: ["pass_30d", "pass_90d"])
        #expect(try #require(known.passProblem(readsPassLengths: false)).contains("end: pass_30d, pass_90d."))
        #expect(PurchaseCatalog.empty.passProblem(readsPassLengths: false) == nil)
    }
}
