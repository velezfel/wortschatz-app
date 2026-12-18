import Foundation
import Network
import Observation
import SwiftData
import SwiftUI
import UIKit

enum SyncOutcome: Equatable {
    case success
    /// Another sync was already running; this call waited for it instead of starting a second one.
    case skipped
    /// There is no device key yet, so nothing is synced (the app works offline).
    case noKey
    case failed(String)
}

/// Backs up progress and downloaded conjugations to the server and restores them.
///
/// One sync = pull (GET since lastServerSync, newer remote rows win) → push (local changes newer than
/// lastPushedAt, in batches) → save. Runs on the main actor; only the network calls suspend, so the
/// UI is never blocked. Any failure leaves local data as it was and is retried on the next trigger.
@MainActor
@Observable
final class SyncService {
    static let lastServerSyncKey = "lastServerSync"
    static let lastPushedAtKey = "lastPushedAt"
    static let lastBackupKey = "lastBackupDate"
    static let batchSize = 500
    /// A batch is also cut when its JSON would pass this size (the server rejects bodies over 1 MB).
    static let maxBatchBytes = 800_000
    static let debounceDelay: Duration = .seconds(30)
    /// Server limits for one conjugation. Larger ones stay local only, so they can't block a batch forever.
    static let maxConjugationEntries = 200
    static let maxConjugationBytes = 16_000

    private(set) var isSyncing = false
    private(set) var lastBackup: Date?
    private(set) var lastError: String?
    /// True when a device key is in the Keychain. Without one nothing is synced.
    private(set) var hasKey = false

    @ObservationIgnored private let context: ModelContext
    /// Built on each sync from the current settings, so a changed address or token applies at once.
    @ObservationIgnored private let makeClient: @MainActor () -> SyncClient?
    @ObservationIgnored private let keyStore: DeviceKeyStoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var runningSync: Task<SyncOutcome, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var isOnline: Bool?

    /// nil client = the server saved in „Einstellungen“; nil keyStore = the real Keychain (tests pass fakes).
    init(context: ModelContext,
         client: SyncClient? = nil,
         settings: CloudSettings? = nil,
         keyStore: DeviceKeyStoring? = nil,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = { .now }) {
        self.context = context
        if let client {
            makeClient = { client }
        } else {
            let settings = settings ?? CloudSettings.shared
            makeClient = { settings.makeClient() }
        }
        self.keyStore = keyStore ?? DeviceKeyStore()
        self.defaults = defaults
        self.now = now
        lastBackup = defaults.object(forKey: Self.lastBackupKey) as? Date
        hasKey = ((try? self.keyStore.existingKey()) ?? nil) != nil
    }

    /// No syncing in SwiftUI previews or while unit tests run in the host app.
    static var isEnabledInThisProcess: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && environment["XCTestConfigurationFilePath"] == nil
    }

    // MARK: Stored sync state

    /// serverTime of the last successful GET.
    var lastServerSync: Int64 {
        get { (defaults.object(forKey: Self.lastServerSyncKey) as? NSNumber)?.int64Value ?? 0 }
        set { defaults.set(NSNumber(value: newValue), forKey: Self.lastServerSyncKey) }
    }

    /// Local changes up to this time (ms, device clock) are on the server.
    var lastPushedAt: Int64 {
        get { (defaults.object(forKey: Self.lastPushedAtKey) as? NSNumber)?.int64Value ?? 0 }
        set { defaults.set(NSNumber(value: newValue), forKey: Self.lastPushedAtKey) }
    }

    // MARK: Triggers

    /// Call once, after the CSV import: first sync (restores everything after a reinstall) and network monitoring.
    func start() {
        startNetworkMonitor()
        trigger()
    }

    /// Sync now, without waiting for the result.
    func trigger() {
        debounceTask?.cancel()
        debounceTask = nil
        Task { await sync() }
    }

    /// Sync ~30 s after the last answer, so a study session sends one request instead of many.
    func scheduleDebouncedSync() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounceDelay)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Sync while the app goes to the background, asking iOS for extra time to finish.
    func syncInBackground() {
        debounceTask?.cancel()
        debounceTask = nil
        let token = BackgroundTaskToken()
        token.begin()
        Task {
            await sync()
            token.end()
        }
    }

    private func startNetworkMonitor() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let online = path.status == .satisfied
            Task { @MainActor in self.networkChanged(online: online) }
        }
        // Main queue: the handler only forwards the status.
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func networkChanged(online: Bool) {
        let wasOffline = isOnline == false
        isOnline = online
        if online, wasOffline, hasPendingChanges() {
            trigger()
        }
    }

    // MARK: Sync

    /// Runs one sync. If one is already running, waits for it and returns `.skipped` (never two at once).
    @discardableResult
    func sync() async -> SyncOutcome {
        if let running = runningSync {
            _ = await running.value
            return .skipped
        }
        return await runExclusively { await self.performSync() }
    }

    /// Runs `work` as the only sync-like operation; others wait for it via `runningSync`.
    private func runExclusively(_ work: @escaping () async -> SyncOutcome) async -> SyncOutcome {
        let task = Task { await work() }
        runningSync = task
        isSyncing = true
        let outcome = await task.value
        runningSync = nil
        isSyncing = false
        return outcome
    }

    private func performSync() async -> SyncOutcome {
        // Never creates a key: that only happens when the user chooses it.
        let key: String
        do {
            guard let stored = try keyStore.existingKey() else { return .noKey }
            key = stored
        } catch {
            return fail(error)
        }
        guard let client = makeClient() else { return fail(SyncError.notConfigured) }

        // a. Pull. Nothing local changes before this succeeds.
        let pull: PullResponse
        do {
            pull = try await client.fetchProgress(since: lastServerSync, key: key)
        } catch {
            return fail(error)
        }

        let words: [Word]
        do {
            words = try context.fetch(FetchDescriptor<Word>())
        } catch {
            return fail(error)
        }
        Self.backfillTimestamps(words)
        let applied = Self.apply(pull, to: words)

        // b. Push local changes. lastPushedAt advances after every successful batch.
        let pushOutcome = await push(words, excluding: applied, key: key, client: client)

        // c. The pulled rows are applied either way, so remember how far we read.
        lastServerSync = pull.serverTime
        try? context.save()

        if case .failed = pushOutcome { return pushOutcome }
        let date = now()
        lastBackup = date
        defaults.set(date, forKey: Self.lastBackupKey)
        lastError = nil
        return .success
    }

    private func push(_ words: [Word], excluding applied: AppliedKeys, key: String, client: SyncClient) async -> SyncOutcome {
        let snapshot = SyncTime.ms(now())
        let items = Self.pendingItems(words, after: lastPushedAt, excluding: applied)
        let batches = Self.pushBatches(items)
        // Everything up to just before the snapshot is either sent or already on the server.
        // (-1 so a change in the same millisecond as the snapshot is sent next time, not lost.)
        let finalCutoff = snapshot - 1

        for (index, batch) in batches.enumerated() {
            let body = PushBody(progress: batch.compactMap(\.progress),
                                conjugations: batch.compactMap(\.conjugation))
            do {
                try await client.push(body, key: key)
            } catch {
                return fail(error)
            }
            // Items are sorted by time, so everything before the next batch is on the server now.
            // Capped by the local snapshot so clock skew from other devices can't hide local changes.
            let nextStart = index + 1 < batches.count ? (batches[index + 1].first?.changedAt ?? snapshot) - 1 : finalCutoff
            lastPushedAt = max(lastPushedAt, min(nextStart, finalCutoff))
        }
        if batches.isEmpty {
            lastPushedAt = max(lastPushedAt, finalCutoff)
        }
        return .success
    }

    private func fail(_ error: Error) -> SyncOutcome {
        let message = (error as? LocalizedError)?.errorDescription ?? "Die Sicherung ist fehlgeschlagen."
        lastError = message
        return .failed(message)
    }

    /// True when some local change has not reached the server yet.
    func hasPendingChanges() -> Bool {
        guard let words = try? context.fetch(FetchDescriptor<Word>()) else { return false }
        let cutoff = lastPushedAt
        return words.contains { word in
            word.progressUpdatedAt.map { SyncTime.ms($0) > cutoff } == true
                || word.conjugationUpdatedAt.map { SyncTime.ms($0) > cutoff } == true
        }
    }

    // MARK: Settings actions

    /// Checks address and token against the server (GET /v1/health). nil = OK, else an error text.
    func testConnection() async -> String? {
        guard let client = makeClient() else { return SyncError.notConfigured.errorDescription }
        do {
            try await client.health()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Verbindung fehlgeschlagen."
        }
    }

    /// Call after the server settings changed: clears the old error and syncs with the new values.
    func settingsChanged() {
        lastError = nil
        trigger()
    }

    /// The current key, to show and copy as recovery key. nil when there is none.
    func recoveryKey() -> String? {
        (try? keyStore.existingKey()) ?? nil
    }

    /// Generates a new key and stores it in the Keychain. Throws if one already exists.
    /// Starts the first sync (uploads local progress).
    func createNewKey() throws -> String {
        let key = try keyStore.createKey()
        hasKey = true
        trigger()
        return key
    }

    /// Switches to another backup (e.g. from the old iPhone).
    /// The server wins: everything it has replaces local data, regardless of dates. Only local progress
    /// for words the server doesn't know yet is uploaded. If the download fails, the old key stays and
    /// nothing local changes.
    @discardableResult
    func replaceKey(_ newKey: String) async -> SyncOutcome {
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DeviceKey.isValid(key) else { return fail(DeviceKeyStoreError.invalidKey) }
        guard makeClient() != nil else { return fail(SyncError.notConfigured) }
        debounceTask?.cancel()
        debounceTask = nil
        while let running = runningSync { _ = await running.value }
        return await runExclusively { await self.performKeyReplacement(key) }
    }

    private func performKeyReplacement(_ key: String) async -> SyncOutcome {
        // 1. Download everything for the new key. The key is saved only once this works.
        guard let client = makeClient() else { return fail(SyncError.notConfigured) }
        let pull: PullResponse
        do {
            pull = try await client.fetchProgress(since: 0, key: key)
        } catch {
            return fail(error)
        }
        let words: [Word]
        do {
            words = try context.fetch(FetchDescriptor<Word>())
            try keyStore.save(key)
            hasKey = true
        } catch {
            return fail(error)
        }

        // 2. Server wins for every word it has.
        Self.backfillTimestamps(words)
        Self.apply(pull, to: words, serverWins: true)

        // 3. Upload only what the server didn't have.
        let known = AppliedKeys(progress: Set(pull.progress.map(\.key)),
                                conjugations: Set(pull.conjugations.map(\.key)))
        let items = Self.pendingItems(words, after: 0, excluding: known)
        lastServerSync = pull.serverTime
        for batch in Self.pushBatches(items) {
            do {
                try await client.push(PushBody(progress: batch.compactMap(\.progress),
                                               conjugations: batch.compactMap(\.conjugation)),
                                      key: key)
            } catch {
                // Some local-only words didn't make it: send everything again next time.
                lastPushedAt = 0
                try? context.save()
                return fail(error)
            }
        }

        // 4. Up to date with the new backup.
        let date = now()
        lastPushedAt = SyncTime.ms(date)
        try? context.save()
        lastBackup = date
        defaults.set(date, forKey: Self.lastBackupKey)
        lastError = nil
        return .success
    }

    /// Deletes everything stored on the server for this key. Local progress stays.
    @discardableResult
    func deleteCloudData() async -> SyncOutcome {
        if let running = runningSync { _ = await running.value }
        do {
            guard let key = try keyStore.existingKey() else { return .noKey }
            guard let client = makeClient() else { throw SyncError.notConfigured }
            try await client.deleteAll(key: key)
        } catch {
            return fail(error)
        }
        lastBackup = nil
        defaults.removeObject(forKey: Self.lastBackupKey)
        lastError = nil
        return .success
    }

    // MARK: Pure steps (static for tests)

    struct AppliedKeys {
        var progress: Set<String> = []
        var conjugations: Set<String> = []
    }

    struct PushItem {
        var changedAt: Int64
        var progress: ProgressDTO?
        var conjugation: ConjugationDTO?
        /// Size of this item in the JSON body.
        var byteSize: Int
    }

    /// Progress saved before the backup existed has no timestamp; give it one so it gets uploaded.
    static func backfillTimestamps(_ words: [Word]) {
        for word in words {
            let hasProgress = word.status != .neu || word.correctCount > 0 || word.wrongCount > 0
            if word.progressUpdatedAt == nil, hasProgress {
                word.progressUpdatedAt = word.lastSeen ?? SyncTime.date(fromMs: 1)
            }
            if word.conjugationUpdatedAt == nil, word.conjugationData != nil {
                word.conjugationUpdatedAt = SyncTime.date(fromMs: 1)
            }
        }
    }

    /// Copies remote rows that are newer than the local data (or all of them when `serverWins`).
    /// Unknown keys are ignored.
    @discardableResult
    static func apply(_ pull: PullResponse, to words: [Word], serverWins: Bool = false) -> AppliedKeys {
        let byKey = Dictionary(words.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var applied = AppliedKeys()

        for row in pull.progress {
            guard let word = byKey[row.key] else { continue }
            if !serverWins, let local = word.progressUpdatedAt, SyncTime.ms(local) >= row.updatedAt { continue }
            word.correctCount = max(0, row.correctCount)
            word.wrongCount = max(0, row.wrongCount)
            word.streak = max(0, row.streak)
            if LearningStatus(rawValue: row.status) != nil { word.statusRaw = row.status }
            word.lastSeen = row.lastSeen.map { SyncTime.date(fromMs: $0) }
            word.progressUpdatedAt = SyncTime.date(fromMs: row.updatedAt)
            applied.progress.insert(row.key)
        }

        for row in pull.conjugations {
            guard let word = byKey[row.key] else { continue }
            if !serverWins, let local = word.conjugationUpdatedAt, SyncTime.ms(local) >= row.updatedAt { continue }
            // Set the stored data directly: the `conjugation` setter would stamp `.now`.
            word.conjugationData = try? JSONEncoder().encode(row.entries)
            word.conjugationUpdatedAt = SyncTime.date(fromMs: row.updatedAt)
            applied.conjugations.insert(row.key)
        }
        return applied
    }

    /// Local changes after `cutoff`, oldest first. Rows just pulled from the server are skipped.
    static func pendingItems(_ words: [Word], after cutoff: Int64, excluding applied: AppliedKeys) -> [PushItem] {
        words.compactMap { word -> PushItem? in
            var progress: ProgressDTO?
            if let updated = word.progressUpdatedAt, SyncTime.ms(updated) > cutoff, !applied.progress.contains(word.key) {
                progress = ProgressDTO(
                    key: word.key,
                    correctCount: max(0, word.correctCount),
                    wrongCount: max(0, word.wrongCount),
                    streak: max(0, word.streak),
                    status: word.statusRaw,
                    lastSeen: word.lastSeen.map { SyncTime.ms($0) },
                    updatedAt: SyncTime.ms(updated)
                )
            }
            var conjugation: ConjugationDTO?
            var conjugationBytes = 0
            if let updated = word.conjugationUpdatedAt, SyncTime.ms(updated) > cutoff,
               !applied.conjugations.contains(word.key),
               let entries = word.conjugation, entries.count <= maxConjugationEntries {
                let dto = ConjugationDTO(key: word.key, entries: entries, updatedAt: SyncTime.ms(updated))
                let bytes = (try? JSONEncoder().encode(dto).count) ?? Int.max
                if bytes <= maxConjugationBytes {
                    conjugation = dto
                    conjugationBytes = bytes
                }
            }
            guard progress != nil || conjugation != nil else { return nil }
            let changedAt = max(progress?.updatedAt ?? 0, conjugation?.updatedAt ?? 0)
            let progressBytes = progress.flatMap { try? JSONEncoder().encode($0).count } ?? 0
            return PushItem(changedAt: changedAt, progress: progress, conjugation: conjugation,
                            byteSize: progressBytes + conjugationBytes)
        }
        .sorted { $0.changedAt < $1.changedAt }
    }

    /// Batches of at most `batchSize` items and about `maxBatchBytes` of JSON, keeping the order.
    static func pushBatches(_ items: [PushItem]) -> [[PushItem]] {
        batches(items, maxCount: batchSize, maxBytes: maxBatchBytes) { $0.byteSize }
    }

    /// Cuts a new batch when the next item would pass `maxCount` items or `maxBytes`.
    /// An item bigger than `maxBytes` on its own still gets its own batch.
    static func batches<T>(_ items: [T], maxCount: Int, maxBytes: Int, byteSize: (T) -> Int) -> [[T]] {
        var result: [[T]] = []
        var current: [T] = []
        var currentBytes = 0
        for item in items {
            let size = byteSize(item) + 2 // separators
            if !current.isEmpty, current.count >= maxCount || currentBytes + size > maxBytes {
                result.append(current)
                current = []
                currentBytes = 0
            }
            current.append(item)
            currentBytes += size
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// Keeps the app running briefly in the background until the sync finishes.
@MainActor
private final class BackgroundTaskToken {
    private var id: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Wortschatz.sync") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

extension EnvironmentValues {
    /// nil in previews and tests.
    @Entry var syncService: SyncService? = nil
}
