import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Wortschatz

// MARK: - Fake network

/// URLProtocol that answers from a handler registered per host, so tests running in parallel
/// (each with its own fake host) never see each other's requests. No real network is used.
final class MockURLProtocol: URLProtocol {
    struct Recorded: Sendable {
        var method: String
        var url: URL?
        var headers: [String: String]
        var body: Data?
    }

    typealias Handler = @Sendable (URLRequest) throws -> (status: Int, body: Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var recorded: [String: [Recorded]] = [:]

    static func register(host: String, handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    static func requests(for host: String) -> [Recorded] {
        lock.withLock { recorded[host] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        let body = request.httpBody ?? request.httpBodyStream.map(Self.readAll)
        let entry = Recorded(method: request.httpMethod ?? "GET",
                             url: request.url,
                             headers: request.allHTTPHeaderFields ?? [:],
                             body: body)
        let handler = Self.lock.withLock { () -> Handler? in
            Self.recorded[host, default: []].append(entry)
            return Self.handlers[host]
        }
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])
            if let response {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Thread-safe counter for handlers that answer differently per call.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

@MainActor
final class InMemoryKeyStore: DeviceKeyStoring {
    var key: String?
    func existingKey() throws -> String? { key }
    func save(_ key: String) throws { self.key = key }
}

private let pushOK = Data(#"{"serverTime":1,"progressApplied":0,"conjugationsApplied":0,"received":{}}"#.utf8)

@MainActor
private func pullData(_ response: PullResponse) throws -> Data {
    try JSONEncoder().encode(response)
}

/// A SyncService wired to an in-memory store, a fake server host and its own UserDefaults suite.
@MainActor
final class SyncHarness {
    let host = "sync-\(UUID().uuidString.lowercased()).test"
    let container: ModelContainer
    let context: ModelContext
    let defaults: UserDefaults
    let keyStore = InMemoryKeyStore()
    let service: SyncService

    static let appToken = "test-app-token"

    /// `withKey: false` = a fresh install with nothing in the Keychain.
    init(withKey: Bool = true) throws {
        container = try ModelContainer(for: Word.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        defaults = try #require(UserDefaults(suiteName: "sync-tests-\(UUID().uuidString)"))
        if withKey { keyStore.key = try DeviceKey.generate() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let baseURL = try #require(URL(string: "https://\(host)"))
        let client = SyncClient(baseURL: baseURL, session: URLSession(configuration: configuration),
                                appToken: Self.appToken)
        service = SyncService(context: context, client: client, keyStore: keyStore, defaults: defaults)
    }

    @discardableResult
    func addWord(_ lemma: String, article: String = "das", sortIndex: Int = 0) -> Word {
        let word = Word(record: WordRecord(lemma: lemma, article: article), sortIndex: sortIndex)
        context.insert(word)
        return word
    }

    func respond(_ handler: @escaping MockURLProtocol.Handler) {
        MockURLProtocol.register(host: host, handler: handler)
    }

    /// Pull answers `pull`, every PUT answers 200.
    func respond(pull: PullResponse) throws {
        let data = try pullData(pull)
        respond { request in request.httpMethod == "GET" ? (200, data) : (200, pushOK) }
    }

    func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    var requests: [MockURLProtocol.Recorded] { MockURLProtocol.requests(for: host) }

    func pushBodies() throws -> [PushBody] {
        try requests.filter { $0.method == "PUT" }.map { try JSONDecoder().decode(PushBody.self, from: $0.body ?? Data()) }
    }
}

// MARK: - Sync

@MainActor
struct SyncTests {
    @Test func millisecondsRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_797_363_167.005)
        #expect(SyncTime.ms(date) == 1_797_363_167_005)
        #expect(SyncTime.ms(SyncTime.date(fromMs: 1_797_363_167_005)) == 1_797_363_167_005)
        #expect(SyncTime.ms(Date(timeIntervalSince1970: 0)) == 0)
    }

    @Test func progressJSONUsesMillisecondsAndNullLastSeen() throws {
        let seen = ProgressDTO(key: "Haus|das", correctCount: 3, wrongCount: 1, streak: 2, status: "lernend",
                               lastSeen: 1_797_363_167_005, updatedAt: 1_797_363_167_006)
        let neverSeen = ProgressDTO(key: "Arm|der", correctCount: 0, wrongCount: 0, streak: 0, status: "neu",
                                    lastSeen: nil, updatedAt: 1)
        let seenJSON = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(seen)) as? [String: Any])
        let neverJSON = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(neverSeen)) as? [String: Any])
        #expect((seenJSON["lastSeen"] as? NSNumber)?.int64Value == 1_797_363_167_005)
        #expect((seenJSON["updatedAt"] as? NSNumber)?.int64Value == 1_797_363_167_006)
        #expect(neverJSON["lastSeen"] is NSNull)

        // The documented server response decodes, with lastSeen = null allowed.
        let response = """
        {"serverTime":1797363168166,"progress":[{"key":"Haus|das","correctCount":3,"wrongCount":1,"streak":2,
        "status":"lernend","lastSeen":null,"updatedAt":1797363167005}],
        "conjugations":[{"key":"gehen|","entries":[{"label":"ich","value":"gehe"}],"updatedAt":1797363167005}]}
        """
        let pull = try JSONDecoder().decode(PullResponse.self, from: Data(response.utf8))
        #expect(pull.serverTime == 1_797_363_168_166)
        #expect(pull.progress.first?.lastSeen == nil)
        #expect(pull.conjugations.first?.entries == [ConjugationEntry(label: "ich", value: "gehe")])
    }

    @Test func recordAndConjugationStampTheirTime() {
        let before = Date.now.addingTimeInterval(-1)
        let word = Word(record: WordRecord(lemma: "gehen"), sortIndex: 0)
        #expect(word.progressUpdatedAt == nil)
        word.record(correct: true)
        #expect((word.progressUpdatedAt ?? .distantPast) > before)
        word.conjugation = [ConjugationEntry(label: "ich", value: "gehe")]
        #expect((word.conjugationUpdatedAt ?? .distantPast) > before)
    }

    @Test func newerRemoteProgressWins() async throws {
        let harness = try SyncHarness()
        let haus = harness.addWord("Haus")
        haus.correctCount = 1
        haus.streak = 1
        haus.statusRaw = "lernend"
        haus.progressUpdatedAt = SyncTime.date(fromMs: 1000)
        let arm = harness.addWord("Arm", article: "der") // no local progress at all
        try harness.context.save()

        try harness.respond(pull: PullResponse(serverTime: 9000, progress: [
            ProgressDTO(key: "Haus|das", correctCount: 6, wrongCount: 1, streak: 5, status: "gemeistert",
                        lastSeen: 1500, updatedAt: 2000),
            ProgressDTO(key: "Arm|der", correctCount: 0, wrongCount: 2, streak: 0, status: "lernend",
                        lastSeen: nil, updatedAt: 500),
            ProgressDTO(key: "Unbekannt|das", correctCount: 1, wrongCount: 0, streak: 1, status: "lernend",
                        lastSeen: nil, updatedAt: 500),
        ]))

        #expect(await harness.service.sync() == .success)
        #expect(haus.correctCount == 6)
        #expect(haus.wrongCount == 1)
        #expect(haus.streak == 5)
        #expect(haus.status == .gemeistert)
        #expect(haus.lastSeen.map(SyncTime.ms) == 1500)
        #expect(haus.progressUpdatedAt.map(SyncTime.ms) == 2000)
        #expect(arm.wrongCount == 2)
        #expect(arm.lastSeen == nil)
        #expect(harness.service.lastServerSync == 9000)
        // Unknown key ignored; rows just restored are not uploaded again.
        #expect(try harness.context.fetch(FetchDescriptor<Word>()).count == 2)
        #expect(try harness.pushBodies().isEmpty)
    }

    @Test func newerLocalProgressWinsAndIsUploaded() async throws {
        let harness = try SyncHarness()
        let haus = harness.addWord("Haus")
        haus.correctCount = 5
        haus.statusRaw = "lernend"
        haus.progressUpdatedAt = SyncTime.date(fromMs: 3000)
        try harness.context.save()

        try harness.respond(pull: PullResponse(serverTime: 9000, progress: [
            ProgressDTO(key: "Haus|das", correctCount: 1, wrongCount: 4, streak: 0, status: "lernend",
                        lastSeen: 100, updatedAt: 2000),
        ]))

        #expect(await harness.service.sync() == .success)
        #expect(haus.correctCount == 5)
        #expect(haus.wrongCount == 0)
        #expect(haus.progressUpdatedAt.map(SyncTime.ms) == 3000)
        let pushed = try harness.pushBodies().flatMap(\.progress)
        #expect(pushed.map(\.key) == ["Haus|das"])
        #expect(pushed.first?.correctCount == 5)
        #expect(pushed.first?.updatedAt == 3000)
    }

    @Test func newerRemoteConjugationWins() async throws {
        let harness = try SyncHarness()
        let gehen = harness.addWord("gehen", article: "")
        gehen.conjugation = [ConjugationEntry(label: "alt", value: "alt")]
        gehen.conjugationUpdatedAt = SyncTime.date(fromMs: 1000)
        let kommen = harness.addWord("kommen", article: "")
        kommen.conjugation = [ConjugationEntry(label: "ich", value: "komme")]
        kommen.conjugationUpdatedAt = SyncTime.date(fromMs: 5000)
        try harness.context.save()

        let remote = [ConjugationEntry(label: "ich", value: "gehe")]
        try harness.respond(pull: PullResponse(serverTime: 9000, conjugations: [
            ConjugationDTO(key: "gehen|", entries: remote, updatedAt: 2000),
            ConjugationDTO(key: "kommen|", entries: [ConjugationEntry(label: "x", value: "x")], updatedAt: 4000),
        ]))

        #expect(await harness.service.sync() == .success)
        #expect(gehen.conjugation == remote)
        #expect(gehen.conjugationUpdatedAt.map(SyncTime.ms) == 2000)
        #expect(kommen.conjugation == [ConjugationEntry(label: "ich", value: "komme")])
        let pushed = try harness.pushBodies().flatMap(\.conjugations)
        #expect(pushed.map(\.key) == ["kommen|"])
    }

    @Test func uploadsInBatchesOf500() async throws {
        let harness = try SyncHarness()
        for index in 0..<1200 {
            let word = harness.addWord("Wort\(index)", sortIndex: index)
            word.correctCount = 1
            word.statusRaw = "lernend"
            word.progressUpdatedAt = SyncTime.date(fromMs: 10_000 + Int64(index))
        }
        try harness.context.save()
        try harness.respond(pull: PullResponse(serverTime: 1))

        #expect(await harness.service.sync() == .success)
        let bodies = try harness.pushBodies()
        #expect(bodies.map(\.progress.count) == [500, 500, 200])
        #expect(Set(bodies.flatMap(\.progress).map(\.key)).count == 1200)
        // Oldest changes first.
        #expect(bodies[0].progress.map(\.updatedAt).max() ?? 0 < bodies[1].progress.map(\.updatedAt).min() ?? 0)
        #expect(harness.service.lastPushedAt >= 11_199)
        #expect(!harness.service.hasPendingChanges())
    }

    @Test func failedBatchIsSentAgainNextTime() async throws {
        let harness = try SyncHarness()
        for index in 0..<1200 {
            let word = harness.addWord("Wort\(index)", sortIndex: index)
            word.correctCount = 1
            word.progressUpdatedAt = SyncTime.date(fromMs: 10_000 + Int64(index))
        }
        try harness.context.save()
        let pull = try pullData(PullResponse(serverTime: 1))
        let puts = CallCounter()
        harness.respond { request in
            guard request.httpMethod == "PUT" else { return (200, pull) }
            return puts.next() == 2 ? (429, Data(#"{"error":{"code":"rate_limited","message":"slow down"}}"#.utf8)) : (200, pushOK)
        }

        let first = await harness.service.sync()
        #expect(first == .failed(SyncError.rateLimited.errorDescription ?? ""))
        // Batch 1 is on the server: the cutoff is just before batch 2.
        #expect(harness.service.lastPushedAt == 10_499)
        #expect(harness.service.hasPendingChanges())

        #expect(await harness.service.sync() == .success)
        let bodies = try harness.pushBodies()
        #expect(bodies.map(\.progress.count) == [500, 500, 500, 200])
        #expect(bodies[2].progress.first?.updatedAt == 10_500)
    }

    /// 0 = no network.
    @Test(arguments: [0, 429, 500, 503])
    func failedPullChangesNothingLocally(status: Int) async throws {
        let harness = try SyncHarness()
        let legacy = harness.addWord("Haus") // progress from before the backup existed
        legacy.correctCount = 2
        legacy.statusRaw = "lernend"
        let recent = harness.addWord("Arm", article: "der")
        recent.wrongCount = 1
        recent.statusRaw = "lernend"
        recent.progressUpdatedAt = SyncTime.date(fromMs: 1000)
        try harness.context.save()
        harness.service.lastServerSync = 77
        harness.service.lastPushedAt = 5

        harness.respond { _ in
            if status == 0 { throw URLError(.notConnectedToInternet) }
            return (status, Data(#"{"error":{"code":"x","message":"x"}}"#.utf8))
        }

        let outcome = await harness.service.sync()
        guard case .failed = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(legacy.progressUpdatedAt == nil)
        #expect(legacy.correctCount == 2)
        #expect(recent.wrongCount == 1)
        #expect(recent.progressUpdatedAt.map(SyncTime.ms) == 1000)
        #expect(harness.service.lastServerSync == 77)
        #expect(harness.service.lastPushedAt == 5)
        #expect(!harness.context.hasChanges)
        #expect(harness.requests.allSatisfy { $0.method == "GET" })
        #expect(harness.service.lastError != nil)
    }

    @Test func legacyProgressIsBackfilledAndUploaded() async throws {
        let harness = try SyncHarness()
        let haus = harness.addWord("Haus")
        haus.correctCount = 2
        haus.statusRaw = "lernend"
        haus.lastSeen = SyncTime.date(fromMs: 4000)
        let gehen = harness.addWord("gehen", article: "")
        gehen.conjugationData = try JSONEncoder().encode([ConjugationEntry(label: "ich", value: "gehe")])
        harness.addWord("Arm", article: "der") // untouched words are not sent
        try harness.context.save()
        try harness.respond(pull: PullResponse(serverTime: 1))

        #expect(await harness.service.sync() == .success)
        let bodies = try harness.pushBodies()
        #expect(bodies.flatMap(\.progress).map(\.key) == ["Haus|das"])
        #expect(bodies.flatMap(\.progress).first?.updatedAt == 4000)
        #expect(bodies.flatMap(\.conjugations).map(\.key) == ["gehen|"])
    }

    @Test func requestsCarryKeyUserAgentAndSince() async throws {
        let harness = try SyncHarness()
        let haus = harness.addWord("Haus")
        haus.record(correct: true)
        try harness.context.save()
        harness.service.lastServerSync = 1234
        try harness.respond(pull: PullResponse(serverTime: 5678))

        #expect(await harness.service.sync() == .success)
        let key = try #require(harness.keyStore.key)
        #expect(DeviceKey.isValid(key))
        let get = try #require(harness.requests.first)
        #expect(get.method == "GET")
        #expect(get.url?.path == "/v1/progress")
        #expect(get.url?.query == "since=1234")
        #expect(get.headers["Authorization"] == "Bearer \(key)")
        #expect(get.headers["User-Agent"] == "Wortschatz/1.0")
        let put = try #require(harness.requests.last)
        #expect(put.method == "PUT")
        #expect(put.headers["Content-Type"] == "application/json")
        #expect(harness.service.lastServerSync == 5678)
    }

    @Test func twoSyncsAtOnceRunOnlyOnce() async throws {
        let harness = try SyncHarness()
        let pull = try pullData(PullResponse(serverTime: 1))
        harness.respond { request in
            Thread.sleep(forTimeInterval: 0.2) // keep the first sync busy
            return request.httpMethod == "GET" ? (200, pull) : (200, pushOK)
        }
        async let first = harness.service.sync()
        async let second = harness.service.sync()
        let outcomes = await [first, second]
        #expect(outcomes.filter { $0 == .success }.count == 1)
        #expect(outcomes.filter { $0 == .skipped }.count == 1)
        #expect(harness.requests.filter { $0.method == "GET" }.count == 1)
    }

    @Test func replacingKeyRestoresFromZero() async throws {
        let harness = try SyncHarness()
        harness.service.lastServerSync = 500
        harness.service.lastPushedAt = 500
        try harness.respond(pull: PullResponse(serverTime: 42))
        let newKey = try DeviceKey.generate()
        let before = SyncTime.ms(.now)

        #expect(await harness.service.replaceKey("  \(newKey)\n") == .success)
        #expect(harness.keyStore.key == newKey)
        #expect(harness.requests.first?.url?.query == "since=0")
        #expect(harness.requests.first?.headers["Authorization"] == "Bearer \(newKey)")
        #expect(harness.service.lastServerSync == 42)
        #expect(harness.service.lastPushedAt >= before)

        #expect(await harness.service.replaceKey("zu-kurz") != .success)
        #expect(harness.keyStore.key == newKey)
    }

    @Test func newKeyServerWinsEvenOverNewerLocalProgress() async throws {
        let harness = try SyncHarness()
        let haus = harness.addWord("Haus")
        haus.correctCount = 1
        haus.streak = 1
        haus.statusRaw = "lernend"
        haus.progressUpdatedAt = SyncTime.date(fromMs: 5000) // newer than the server row
        let arm = harness.addWord("Arm", article: "der") // only practised on this iPhone
        arm.wrongCount = 1
        arm.statusRaw = "lernend"
        arm.progressUpdatedAt = SyncTime.date(fromMs: 3000)
        harness.addWord("Bein") // never practised: nothing to upload
        try harness.context.save()

        try harness.respond(pull: PullResponse(serverTime: 9000, progress: [
            ProgressDTO(key: "Haus|das", correctCount: 20, wrongCount: 0, streak: 5, status: "gemeistert",
                        lastSeen: 900, updatedAt: 1000),
        ]))
        let before = SyncTime.ms(.now)

        #expect(await harness.service.replaceKey(try DeviceKey.generate()) == .success)
        #expect(haus.correctCount == 20)
        #expect(haus.streak == 5)
        #expect(haus.status == .gemeistert)
        #expect(haus.progressUpdatedAt.map(SyncTime.ms) == 1000)
        // Only the word the server didn't have goes up.
        #expect(try harness.pushBodies().flatMap(\.progress).map(\.key) == ["Arm|der"])
        #expect(harness.service.lastServerSync == 9000)
        #expect(harness.service.lastPushedAt >= before)
        #expect(!harness.service.hasPendingChanges())
    }

    @Test func newKeyDownloadFailureKeepsOldKeyAndData() async throws {
        let harness = try SyncHarness()
        let oldKey = try DeviceKey.generate()
        harness.keyStore.key = oldKey
        let haus = harness.addWord("Haus")
        haus.correctCount = 1
        haus.progressUpdatedAt = SyncTime.date(fromMs: 5000)
        try harness.context.save()
        harness.service.lastServerSync = 77
        harness.respond { _ in throw URLError(.notConnectedToInternet) }

        #expect(await harness.service.replaceKey(try DeviceKey.generate()) != .success)
        #expect(harness.keyStore.key == oldKey)
        #expect(haus.correctCount == 1)
        #expect(harness.service.lastServerSync == 77)
        #expect(!harness.context.hasChanges)
    }

    @Test func deleteSendsDelete() async throws {
        let harness = try SyncHarness()
        harness.respond { _ in (200, Data(#"{"deleted":true}"#.utf8)) }
        #expect(await harness.service.deleteCloudData() == .success)
        #expect(harness.requests.map(\.method) == ["DELETE"])
    }

    @Test func batchesSplitByCount() {
        let batches = SyncService.batches(Array(0..<1001), maxCount: 500, maxBytes: 800_000) { _ in 100 }
        #expect(batches.map(\.count) == [500, 500, 1])
        #expect(SyncService.batches([Int](), maxCount: 500, maxBytes: 800_000) { _ in 100 }.isEmpty)
    }

    @Test func batchesSplitBySizeAndKeepOrder() {
        // 300 KB each: two fit in 800 KB, the third starts a new batch.
        let sized = SyncService.batches(Array(0..<5), maxCount: 500, maxBytes: 800_000) { _ in 300_000 }
        #expect(sized == [[0, 1], [2, 3], [4]])
        // An item bigger than the limit still goes, alone.
        let huge = SyncService.batches([1, 2, 3], maxCount: 500, maxBytes: 800_000) { $0 == 2 ? 900_000 : 10 }
        #expect(huge == [[1], [2], [3]])
    }

    @Test func bigConjugationsAreSplitUnder800KB() async throws {
        let harness = try SyncHarness()
        // ~10 KB per conjugation × 120 ≈ 1.2 MB: one batch by count, but too big for one body.
        let longValue = String(repeating: "x", count: 10_000)
        for index in 0..<120 {
            let verb = harness.addWord("verb\(index)", article: "", sortIndex: index)
            verb.conjugation = [ConjugationEntry(label: "ich", value: longValue)]
            verb.conjugationUpdatedAt = SyncTime.date(fromMs: 10_000 + Int64(index))
        }
        try harness.context.save()
        try harness.respond(pull: PullResponse(serverTime: 1))

        #expect(await harness.service.sync() == .success)
        let puts = harness.requests.filter { $0.method == "PUT" }
        #expect(puts.count >= 2)
        #expect(puts.allSatisfy { ($0.body?.count ?? 0) <= SyncService.maxBatchBytes })
        let keys = try harness.pushBodies().flatMap(\.conjugations).map(\.key)
        #expect(keys.count == 120)
        #expect(Set(keys).count == 120)
    }

    @Test func oversizedConjugationStaysLocalButProgressIsSent() async throws {
        let harness = try SyncHarness()
        let verb = harness.addWord("gehen", article: "")
        verb.conjugation = [ConjugationEntry(label: "ich", value: String(repeating: "x", count: 20_000))]
        verb.record(correct: true)
        try harness.context.save()
        try harness.respond(pull: PullResponse(serverTime: 1))

        #expect(await harness.service.sync() == .success)
        let bodies = try harness.pushBodies()
        #expect(bodies.flatMap(\.progress).map(\.key) == ["gehen|"])
        #expect(bodies.flatMap(\.conjugations).isEmpty)
        #expect(verb.conjugation?.first?.value.count == 20_000) // kept locally
    }
}

// MARK: - Stress

@MainActor
struct SyllableTests {
    @Test func splitsByVowelNuclei() {
        #expect(Syllables.split("Abfahrt") == ["Ab", "fahrt"])
        #expect(Syllables.split("aber") == ["a", "ber"])
        #expect(Syllables.split("Situation") == ["Si", "tu", "a", "ti", "on"])
        #expect(Syllables.split("Mädchen") == ["Mäd", "chen"]) // "ch" is not broken
        #expect(Syllables.split("Zeit") == ["Zeit"]) // ei is one nucleus
        #expect(Syllables.split("Auto") == ["Au", "to"])
        #expect(Syllables.split("") == [])
    }

    @Test func underlinesTheStressedSyllable() {
        #expect(Syllables.stressedSyllable(in: "Abfahrt", stress: 1) == "Ab")
        #expect(Syllables.stressedSyllable(in: "aber", stress: 1) == "a")
        // The list says Situation is stressed on syllable 3: Situ-a-tion.
        #expect(Syllables.stressedSyllable(in: "Situation", stress: 3) == "a")
        #expect(Syllables.stressedSyllable(in: "Situation", stress: 4) == "ti")
    }

    @Test func nothingUnderlinedWithoutAFittingNumber() {
        #expect(Syllables.stressedSyllable(in: "Abfahrt", stress: nil) == nil)
        #expect(Syllables.stressedSyllable(in: "Abfahrt", stress: 0) == nil)
        #expect(Syllables.stressedSyllable(in: "Abfahrt", stress: 3) == nil)
        let plain = Syllables.attributed(lemma: "Abfahrt", stress: nil)
        #expect(plain.runs.allSatisfy { $0.underlineStyle == nil })
        #expect(String(plain.characters) == "Abfahrt")
    }

    @Test func attributedTextUnderlinesOnlyThatSyllable() {
        let text = Syllables.attributed(prefix: "sich ", lemma: "abfahren", stress: 1)
        let underlined = text.runs.filter { $0.underlineStyle != nil }.map { String(text[$0.range].characters) }
        #expect(underlined == ["ab"])
        #expect(String(text.characters) == "sich abfahren")
    }

    @Test func csvColumnsAreRead() {
        let rows = CSVParser.records("lemma,article,ipa,stress_syllable\nAbfahrt,die,ˈapˌfaːrt,1\naber,,,\nHaus,das,/haʊ̯s/,x\n")
        let records = rows.compactMap { WordRecord(row: $0) }
        #expect(records[0].stressSyllable == 1)
        #expect(records[0].ipa == "ˈapˌfaːrt")
        #expect(records[1].stressSyllable == nil)
        #expect(records[1].ipa == "")
        #expect(records[2].stressSyllable == nil)
        #expect(records[2].ipa == "haʊ̯s")
        let word = Word(record: records[0], sortIndex: 0)
        #expect(word.stressSyllable == 1 && word.ipa == "ˈapˌfaːrt")
    }
}

// MARK: - Device key

@MainActor
struct DeviceKeyTests {
    @Test func generatedKeyIsBase64URLWith43Characters() throws {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for _ in 0..<50 {
            let key = try DeviceKey.generate()
            #expect(key.count == 43)
            #expect(key.allSatisfy { allowed.contains($0) })
            #expect(DeviceKey.isValid(key))
        }
        #expect(try DeviceKey.generate() != DeviceKey.generate())
    }

    @Test func base64URLAlphabetAndNoPadding() {
        #expect(DeviceKey.base64url(Data([0xFB, 0xFF])) == "-_8")
        #expect(!DeviceKey.isValid(String(repeating: "a", count: 42)))
        #expect(!DeviceKey.isValid(String(repeating: "a", count: 42) + "="))
        #expect(!DeviceKey.isValid(String(repeating: "a", count: 42) + "+"))
        #expect(DeviceKey.isValid(String(repeating: "a", count: 41) + "-_"))
    }

    @Test func lengthRangeIs43To128() {
        let base = String(repeating: "a", count: 43)
        #expect(DeviceKey.isValid(base))
        #expect(DeviceKey.isValid(String(repeating: "Z", count: 128)))
        #expect(!DeviceKey.isValid(String(repeating: "Z", count: 129)))
        #expect(!DeviceKey.isValid(String(base.dropLast()) ))
        #expect(!DeviceKey.isValid(String(base.dropLast()) + " "))
        #expect(!DeviceKey.isValid(String(base.dropLast()) + "é"))
    }

    @Test func existingKeyIsNeverReplacedByANewOne() throws {
        let store = InMemoryKeyStore()
        let first = try store.createKey()
        #expect(DeviceKey.isValid(first))
        #expect(store.key == first)
        #expect(throws: DeviceKeyStoreError.self) { try store.createKey() }
        #expect(store.key == first)
    }

    @Test func serviceCreateNewKeyRefusesWhenOneExists() throws {
        let harness = try SyncHarness(withKey: false)
        #expect(!harness.service.hasKey)
        let created = try harness.service.createNewKey()
        #expect(harness.keyStore.key == created)
        #expect(harness.service.hasKey)
        #expect(throws: DeviceKeyStoreError.self) { try harness.service.createNewKey() }
        #expect(harness.keyStore.key == created)
    }
}

// MARK: - App token and first run

@MainActor
struct AppTokenTests {
    @Test func syncWithoutKeyDoesNothingAndCreatesNoKey() async throws {
        let harness = try SyncHarness(withKey: false)
        try harness.respond(pull: PullResponse(serverTime: 1))
        #expect(await harness.service.sync() == .noKey)
        #expect(harness.keyStore.key == nil)
        #expect(harness.requests.isEmpty)
    }

    @Test func rejectedKeyIsNotSaved() async throws {
        let harness = try SyncHarness(withKey: false)
        harness.respond { _ in (401, Data(#"{"error":{"code":"unauthorized","message":"no"}}"#.utf8)) }

        let outcome = await harness.service.replaceKey(try DeviceKey.generate())
        #expect(outcome == .failed(SyncError.unauthorized.errorDescription ?? ""))
        #expect(harness.keyStore.key == nil)
        #expect(!harness.service.hasKey)
    }

    @Test func keyIsNotSavedWhenTheNetworkFails() async throws {
        let harness = try SyncHarness(withKey: false)
        harness.respond { _ in throw URLError(.notConnectedToInternet) }
        let outcome = await harness.service.replaceKey(try DeviceKey.generate())
        #expect(outcome == .failed(SyncError.network.errorDescription ?? ""))
        #expect(harness.keyStore.key == nil)
    }

    @Test func acceptedKeyIsSavedAndRestoresProgress() async throws {
        let harness = try SyncHarness(withKey: false)
        let haus = harness.addWord("Haus")
        try harness.context.save()
        try harness.respond(pull: PullResponse(serverTime: 9, progress: [
            ProgressDTO(key: "Haus|das", correctCount: 3, wrongCount: 0, streak: 3, status: "lernend",
                        lastSeen: nil, updatedAt: 100),
        ]))
        let key = try DeviceKey.generate()

        #expect(await harness.service.replaceKey(key) == .success)
        #expect(harness.keyStore.key == key)
        #expect(harness.service.hasKey)
        #expect(haus.correctCount == 3)
        #expect(harness.requests.first?.url?.query == "since=0")
    }

    @Test func everyRequestCarriesTheAppToken() async throws {
        let harness = try SyncHarness(withKey: false)
        let word = harness.addWord("Haus")
        word.record(correct: true)
        try harness.context.save()
        harness.respond { _ in (200, Data(#"{"serverTime":1,"progress":[],"conjugations":[],"deleted":true}"#.utf8)) }

        // Key test, GET, PUT, DELETE and health.
        let key = try DeviceKey.generate()
        #expect(await harness.service.replaceKey(key) == .success)
        #expect(await harness.service.sync() == .success)
        #expect(await harness.service.deleteCloudData() == .success)
        let client = SyncClient(baseURL: try #require(URL(string: "https://\(harness.host)")),
                                session: harness.makeSession(), appToken: SyncHarness.appToken)
        try await client.health()
        try await client.health(key: key)

        let methods = Set(harness.requests.map(\.method))
        #expect(methods == ["GET", "PUT", "DELETE"])
        #expect(harness.requests.contains { $0.url?.path == "/v1/health" })
        #expect(harness.requests.count >= 5)
        for request in harness.requests {
            #expect(request.headers["X-App-Token"] == SyncHarness.appToken)
        }
        // The bearer key goes along on the progress calls.
        for request in harness.requests where request.url?.path == "/v1/progress" {
            #expect(request.headers["Authorization"] == "Bearer \(key)")
        }
    }

    @Test func settingsNormalizeTheServerAddress() {
        #expect(CloudSettings.normalizedURL("https://beispiel.workers.dev/")?.absoluteString == "https://beispiel.workers.dev")
        #expect(CloudSettings.normalizedURL("  beispiel.workers.dev ")?.absoluteString == "https://beispiel.workers.dev")
        #expect(CloudSettings.normalizedURL("http://beispiel.workers.dev") == nil)
        #expect(CloudSettings.normalizedURL("https://localhost") == nil)
        #expect(CloudSettings.normalizedURL("") == nil)
        #expect(CloudSettings.normalizedURL("https://a.b/?x=1") == nil)
    }

    @Test func settingsValidateTheToken() {
        #expect(CloudSettings.isValidToken("abc-123_XYZ"))
        #expect(!CloudSettings.isValidToken(""))
        #expect(!CloudSettings.isValidToken("mit leerzeichen"))
        #expect(!CloudSettings.isValidToken("zeile\nzwei"))
    }

    @Test func settingsBuildAClientOnlyWhenComplete() throws {
        let defaults = try #require(UserDefaults(suiteName: "CloudSettingsTests-\(UUID().uuidString)"))
        let store = MemoryTokenStore()
        let settings = CloudSettings(defaults: defaults, tokenStore: store)
        #expect(settings.makeClient() == nil)
        try settings.saveBaseURL("https://beispiel.workers.dev")
        #expect(settings.makeClient() == nil)
        try settings.saveToken("test-token")
        let client = try #require(settings.makeClient())
        #expect(client.baseURL.absoluteString == "https://beispiel.workers.dev")
        #expect(client.appToken == "test-token")
        // Survives a relaunch.
        let reloaded = CloudSettings(defaults: defaults, tokenStore: store)
        #expect(reloaded.isConfigured)
        try reloaded.clear()
        #expect(reloaded.makeClient() == nil)
        #expect(defaults.string(forKey: CloudSettings.baseURLKey) == nil)
    }

    @Test func syncWithoutSettingsFailsWithoutNetwork() async throws {
        let container = try ModelContainer(for: Word.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = try #require(UserDefaults(suiteName: "CloudSettingsTests-\(UUID().uuidString)"))
        let settings = CloudSettings(defaults: defaults, tokenStore: MemoryTokenStore())
        let keyStore = InMemoryKeyStore()
        keyStore.key = String(repeating: "a", count: 43)
        let service = SyncService(context: container.mainContext, settings: settings, keyStore: keyStore, defaults: defaults)
        let outcome = await service.sync()
        #expect(outcome == .failed(SyncError.notConfigured.errorDescription ?? ""))
    }
}

// MARK: - Migration

/// The Word model as it was before the backup fields existed.
enum LegacySchemaV1 {
    @Model
    final class Word {
        @Attribute(.unique) var key: String
        var lemma: String
        var article: String
        var plural: String
        var pluralNotation: String
        var pluralCheck: String
        var forms: String
        var reflexive: String
        var preposition: String
        var level: String
        var example: String
        var topic: String
        var sortIndex: Int
        var inCurrentList: Bool
        var correctCount: Int
        var wrongCount: Int
        var streak: Int
        var lastSeen: Date?
        var statusRaw: String
        var conjugationData: Data? = nil

        init(lemma: String, article: String) {
            key = "\(lemma)|\(article)"
            self.lemma = lemma
            self.article = article
            plural = ""
            pluralNotation = ""
            pluralCheck = ""
            forms = ""
            reflexive = ""
            preposition = ""
            level = "A1"
            example = ""
            topic = ""
            sortIndex = 0
            inCurrentList = true
            correctCount = 0
            wrongCount = 0
            streak = 0
            lastSeen = nil
            statusRaw = "neu"
        }
    }
}

@MainActor
struct MigrationTests {
    @Test func existingProgressSurvivesTheNewFields() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Wortschatz.store")
        let seen = Date(timeIntervalSince1970: 1_797_000_000)
        let conjugation = try JSONEncoder().encode([ConjugationEntry(label: "ich", value: "gehe")])

        do {
            let container = try ModelContainer(for: LegacySchemaV1.Word.self, configurations: ModelConfiguration(url: url))
            let context = ModelContext(container)
            let haus = LegacySchemaV1.Word(lemma: "Haus", article: "das")
            haus.correctCount = 4
            haus.wrongCount = 2
            haus.streak = 3
            haus.lastSeen = seen
            haus.statusRaw = "lernend"
            context.insert(haus)
            let gehen = LegacySchemaV1.Word(lemma: "gehen", article: "")
            gehen.conjugationData = conjugation
            context.insert(gehen)
            try context.save()
        }

        let container = try ModelContainer(for: Word.self, configurations: ModelConfiguration(url: url))
        let words = try ModelContext(container).fetch(FetchDescriptor<Word>())
        let haus = try #require(words.first { $0.key == "Haus|das" })
        #expect(haus.correctCount == 4)
        #expect(haus.wrongCount == 2)
        #expect(haus.streak == 3)
        #expect(haus.lastSeen == seen)
        #expect(haus.status == .lernend)
        #expect(haus.progressUpdatedAt == nil)
        let gehen = try #require(words.first { $0.key == "gehen|" })
        #expect(gehen.conjugation == [ConjugationEntry(label: "ich", value: "gehe")])
        #expect(gehen.conjugationUpdatedAt == nil)
    }
}


/// In-memory app token store for the settings tests.
@MainActor
final class MemoryTokenStore: AppTokenStoring {
    private var value: String?
    func token() throws -> String? { value }
    func save(_ token: String) throws { value = token }
    func delete() throws { value = nil }
}

