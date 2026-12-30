import Foundation

final class IntroEligibility: @unchecked Sendable {
    private struct Asked {
        let reading: Task<Bool, Never>?
        let known: Bool?
    }

    private let client: any StoreKitClient
    private let patience: Duration
    private let lock = NSLock()
    private var answers: [String: Bool] = [:]
    private var readings: [String: Task<Bool, Never>] = [:]
    private var turn = 0

    init(client: any StoreKitClient, patience: Duration) {
        self.client = client
        self.patience = patience
    }

    func eligible(_ productIDs: [String]) async -> Set<String> {
        await withTaskGroup(of: String?.self) { group in
            for id in productIDs {
                let asked = ask(id)
                group.addTask { [patience] in await Self.answer(asked, within: patience) ? id : nil }
            }
            return await group.reduce(into: []) { found, id in if let id { found.insert(id) } }
        }
    }

    func forget() {
        lock.withLock {
            turn += 1
            answers = answers.mapValues { _ in false }
            readings = [:]
        }
    }

    private static func answer(_ asked: Asked, within patience: Duration) async -> Bool {
        guard let reading = asked.reading else { return asked.known ?? false }
        guard let known = asked.known else { return await reading.value }
        return await StoreKitPurchasing.answer(within: patience) { await reading.value } ?? known
    }

    private func ask(_ id: String) -> Asked {
        lock.withLock {
            if answers[id] == true { return Asked(reading: nil, known: true) }
            let reading = readings[id] ?? read(id, turn: turn)
            readings[id] = reading
            return Asked(reading: reading, known: answers[id])
        }
    }

    private func read(_ id: String, turn: Int) -> Task<Bool, Never> {
        Task { [self, client] in
            let answer = await client.isEligibleForIntroOffer(productID: id)
            lock.withLock {
                guard turn == self.turn else { return }
                answers[id] = answer
                readings[id] = nil
            }
            return answer
        }
    }
}
