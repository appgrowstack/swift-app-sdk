import Foundation
import UserNotifications

public enum RegistrationFailure: Error {
    case apns(any Error)
    case send(any Error)
    case unregister(any Error)
}

@MainActor
public final class NotificationRegistration {

    private let permission: any NotificationPermission
    private let application: (any RemoteNotificationRegistering)?
    private let store: any RegistrationStore
    private let environment: APNsEnvironment
    private let context: @Sendable () -> DeviceContext
    private let send: @Sendable (DeviceRegistration) async throws -> Void
    private let unregister: @Sendable (String) async throws -> Void
    private let onFailure: @MainActor (RegistrationFailure) -> Void

    private var device: DeviceRegistration?
    private var isSyncing = false
    private var syncAgain = false

    public init(
        environment: APNsEnvironment = .current,
        store: any RegistrationStore = UserDefaultsRegistrationStore(),
        context: @escaping @Sendable () -> DeviceContext = { .current },
        permission: any NotificationPermission = SystemNotificationPermission(),
        application: (any RemoteNotificationRegistering)? = nil,
        onFailure: @escaping @MainActor (RegistrationFailure) -> Void = { _ in },
        send: @escaping @Sendable (DeviceRegistration) async throws -> Void,
        unregister: @escaping @Sendable (String) async throws -> Void
    ) {
        self.environment = environment
        self.store = store
        self.context = context
        self.permission = permission
        self.application = application
        self.onFailure = onFailure
        self.send = send
        self.unregister = unregister
    }

    public func authorization() async -> NotificationAuthorization {
        await permission.authorization()
    }

    @discardableResult
    public func requestAuthorization(
        options: UNAuthorizationOptions = [.alert, .badge, .sound],
        provisional: Bool = false
    ) async throws -> NotificationAuthorization {
        _ = try await permission.requestAuthorization(options: provisional ? options.union(.provisional) : options)
        return await refresh()
    }

    public var account: String? { store.account }

    @discardableResult
    public func signIn(account: String) async -> NotificationAuthorization {
        store.account = account
        return await refresh()
    }

    public func signOut() async {
        if let token = store.registered?.registration.token ?? store.token {
            store.tokenToUnregister = token
        }
        store.account = nil
        store.registered = nil
        await sync()
    }

    public func forgetAccount() {
        store.account = nil
        store.registered = nil
    }

    @discardableResult
    public func refresh() async -> NotificationAuthorization {
        let authorization = await permission.authorization()
        if authorization.allowsDelivery {
            (application ?? Self.systemApplication).registerForRemoteNotifications()
        }
        if authorization.allowsDelivery, store.token == nil {
            await sync()
        } else {
            await submit(token: store.token, authorization: authorization)
        }
        return authorization
    }

    public func didRegisterForRemoteNotifications(deviceToken: Data) {
        Task { await receive(deviceToken: deviceToken) }
    }

    public func didFailToRegisterForRemoteNotifications(error: any Error) {
        onFailure(.apns(error))
    }

    func receive(deviceToken: Data) async {
        let token = deviceToken.lowercaseHex
        store.token = token
        await submit(token: token, authorization: await permission.authorization())
    }

    func submit(token: String?, authorization: NotificationAuthorization) async {
        let context = context()
        device = DeviceRegistration(
            token: token,
            apnsEnvironment: environment,
            timeZone: context.timeZone,
            locale: context.locale,
            appVersion: context.appVersion,
            authorization: authorization
        )
        await sync()
    }

    private func sync() async {
        guard !isSyncing else {
            syncAgain = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            syncAgain = false
            await unregisterLeftover()
            await registerIfChanged()
        } while syncAgain
    }

    private func unregisterLeftover() async {
        guard let token = store.tokenToUnregister else { return }
        do {
            try await unregister(token)
            if store.tokenToUnregister == token { store.tokenToUnregister = nil }
        } catch {
            onFailure(.unregister(error))
        }
    }

    private func registerIfChanged() async {
        guard let account = store.account, let device else { return }
        let next = RegisteredDevice(account: account, registration: device)
        guard next != store.registered else { return }
        do {
            try await send(device)
        } catch {
            onFailure(.send(error))
            return
        }
        guard store.account == account else { return }
        store.registered = next
        if store.tokenToUnregister == device.token { store.tokenToUnregister = nil }
    }
}
