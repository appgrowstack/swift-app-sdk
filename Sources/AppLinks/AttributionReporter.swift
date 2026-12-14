import Foundation

@MainActor
public final class AttributionReporter {
    public static let defaultURLGrace: Duration = .seconds(3)
    public static let defaultMaxAttempts = 20
    public static let defaultPasteHold: Duration = .seconds(600)

    private let installID: String
    private let appVersion: String
    private let resolver: any AttributionResolving
    private let storage: any AttributionStorage
    private let appleAds: any AppleAdsTokenSource
    private let urlGrace: Duration
    private let pasteHold: Duration
    private let maxAttempts: Int
    private let sleep: @Sendable (Duration) async -> Void
    private var waiter: CheckedContinuation<Void, Never>?
    private var pasteWaiter: CheckedContinuation<Void, Never>?
    private var pasteHeld = false
    private var pastedURL: String?
    private var inFlight = false

    public let isFirstLaunch: Bool

    public init(
        installID: String,
        appVersion: String,
        resolver: any AttributionResolving,
        storage: any AttributionStorage = UserDefaultsAttributionStorage(),
        appleAds: any AppleAdsTokenSource = AdServicesTokenSource(),
        firstOpenAt: Date? = nil,
        urlGrace: Duration = AttributionReporter.defaultURLGrace,
        pasteHold: Duration = AttributionReporter.defaultPasteHold,
        maxAttempts: Int = AttributionReporter.defaultMaxAttempts,
        now: () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.installID = installID
        self.appVersion = appVersion
        self.resolver = resolver
        self.storage = storage
        self.appleAds = appleAds
        self.urlGrace = urlGrace
        self.pasteHold = pasteHold
        self.maxAttempts = max(1, maxAttempts)
        self.sleep = sleep
        let stored = storage.firstOpenAt
        isFirstLaunch = stored == nil
        let known = firstOpenAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
        let earliest = [stored, known, stored == nil ? Int64((now().timeIntervalSince1970 * 1000).rounded()) : nil].compactMap { $0 }.min()
        if let earliest, earliest != stored { storage.firstOpenAt = earliest }
    }

    public var attribution: Attribution? { storage.attribution }

    public func noteOpenedURL(_ url: URL) {
        guard isFirstLaunch, !storage.isFinished, storage.openedURL == nil,
              url.scheme == "https", url.absoluteString.utf8.count <= 2048
        else { return }
        storage.openedURL = url.absoluteString
        resumeWaiter()
    }

    public var isWaitingForPaste: Bool { pasteHeld }

    public func holdForPaste() {
        guard isFirstLaunch, !storage.isFinished, pastedURL == nil else { return }
        pasteHeld = true
    }

    public func notePastedURL(_ url: URL) {
        guard isFirstLaunch, !storage.isFinished, url.scheme == "https", url.absoluteString.utf8.count <= 2048 else {
            releasePaste()
            return
        }
        pastedURL = url.absoluteString
        releasePaste()
    }

    public func releasePaste() {
        pasteHeld = false
        pasteWaiter?.resume()
        pasteWaiter = nil
    }

    @discardableResult
    public func reportIfNeeded() async -> Attribution? {
        if storage.isFinished { return storage.attribution }
        guard !inFlight else { return nil }
        inFlight = true
        defer { inFlight = false }

        if isFirstLaunch, storage.openedURL == nil {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiter = continuation
                let grace = urlGrace
                let sleep = sleep
                Task { @MainActor [weak self] in
                    await sleep(grace)
                    self?.resumeWaiter()
                }
            }
        }

        if pasteHeld {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                pasteWaiter = continuation
                let hold = pasteHold
                let sleep = sleep
                Task { @MainActor [weak self] in
                    await sleep(hold)
                    self?.releasePaste()
                }
            }
        }

        let request = AttributionRequest(
            installID: installID,
            appVersion: appVersion,
            firstOpenAt: storage.firstOpenAt ?? 0,
            openedURL: storage.openedURL,
            pastedURL: pastedURL,
            appleAdsToken: await appleAds.token()
        )
        switch await resolver.resolve(request) {
        case .decided(let answer):
            storage.attribution = answer
            finish()
            return answer
        case .rejected:
            finish()
            return nil
        case .retryLater:
            storage.attempts += 1
            if storage.attempts >= maxAttempts { finish() }
            return nil
        }
    }

    private func finish() {
        storage.isFinished = true
        storage.openedURL = nil
    }

    private func resumeWaiter() {
        waiter?.resume()
        waiter = nil
    }
}
