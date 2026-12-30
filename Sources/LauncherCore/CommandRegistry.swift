import Foundation

/// Central registry that fans queries out across enabled CommandProviders,
/// applies frecency boosts, and publishes grouped sections for the launcher UI.
@MainActor
public final class CommandRegistry: ObservableObject {
    private static let disabledProvidersKey = "com.claippy.launcher.disabledProviders"

    @Published public private(set) var sections: [CommandSection] = []
    @Published public private(set) var flatItems: [CommandItem] = []
    @Published public private(set) var isSearching: Bool = false
    @Published public private(set) var disabledProviderIDs: Set<String>

    public let frecencyStore: FrecencyStore

    private var providers: [any CommandProvider] = []
    private let userDefaults: UserDefaults
    private var activeSearchTask: Task<Void, Never>?

    public init(
        frecencyStore: FrecencyStore = FrecencyStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.frecencyStore = frecencyStore
        self.userDefaults = userDefaults
        let saved = userDefaults.stringArray(forKey: Self.disabledProvidersKey) ?? []
        self.disabledProviderIDs = Set(saved)
    }

    public var registeredProviders: [any CommandProvider] {
        providers
    }

    public func register(_ provider: any CommandProvider) {
        providers.removeAll { $0.id == provider.id }
        providers.append(provider)
    }

    public func isProviderEnabled(_ providerID: String) -> Bool {
        !disabledProviderIDs.contains(providerID)
    }

    public func setProvider(_ providerID: String, enabled: Bool) {
        if enabled {
            disabledProviderIDs.remove(providerID)
        } else {
            disabledProviderIDs.insert(providerID)
        }
        userDefaults.set(Array(disabledProviderIDs).sorted(), forKey: Self.disabledProvidersKey)
    }

    public func warmUpAll() {
        let currentProviders = providers
        Task {
            await withTaskGroup(of: Void.self) { group in
                for provider in currentProviders {
                    group.addTask {
                        await provider.warmUp()
                    }
                }
            }
        }
    }

    public func search(query: String) {
        activeSearchTask?.cancel()
        isSearching = true

        let shouldDebounce = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        activeSearchTask = Task { [weak self] in
            if shouldDebounce {
                try? await Task.sleep(nanoseconds: 30_000_000) // 30ms coalescing on rapid typing
                guard !Task.isCancelled else { return }
            }
            guard let self else { return }
            let computed = await self.computeSections(for: query)
            guard !Task.isCancelled else { return }
            self.sections = computed
            self.flatItems = computed.flatMap(\.items)
            self.isSearching = false
        }
    }

    /// Awaitable search helper for deterministic testing and synchronous refreshes.
    @discardableResult
    public func searchNow(query: String) async -> [CommandSection] {
        activeSearchTask?.cancel()
        let computed = await computeSections(for: query)
        sections = computed
        flatItems = computed.flatMap(\.items)
        isSearching = false
        return computed
    }

    public func recordExecution(of item: CommandItem) {
        frecencyStore.recordUse(commandID: item.id)
    }

    // MARK: - Aggregation

    private func computeSections(for query: String) async -> [CommandSection] {
        let activeProviders = providers.filter { isProviderEnabled($0.id) }
        guard !activeProviders.isEmpty else { return [] }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawResults: [(providerPriority: Int, items: [CommandItem])] = await withTaskGroup(
            of: (Int, [CommandItem]).self
        ) { group in
            for provider in activeProviders {
                let priority = provider.priority
                group.addTask {
                    let items = await provider.results(for: trimmed)
                    return (priority, items)
                }
            }

            var collected: [(Int, [CommandItem])] = []
            for await pair in group {
                collected.append(pair)
            }
            return collected
        }

        // Apply frecency boost and group by sectionTitle
        struct SectionBucket {
            var priority: Int
            var topScore: Double
            var items: [CommandItem]
        }

        var buckets: [String: SectionBucket] = [:]

        for (providerPriority, items) in rawResults {
            for item in items {
                let boost = frecencyStore.boost(for: item.id)
                // Only add full frecency boost when the item either matched or query is empty
                let adjustedScore = item.score + (trimmed.isEmpty ? boost : boost * 0.55)
                let boostedItem = item.withAdjustedScore(adjustedScore)

                if var bucket = buckets[item.sectionTitle] {
                    bucket.priority = max(bucket.priority, providerPriority)
                    bucket.topScore = max(bucket.topScore, adjustedScore)
                    bucket.items.append(boostedItem)
                    buckets[item.sectionTitle] = bucket
                } else {
                    buckets[item.sectionTitle] = SectionBucket(
                        priority: providerPriority,
                        topScore: adjustedScore,
                        items: [boostedItem]
                    )
                }
            }
        }

        let sortedSectionKeys = buckets.keys.sorted { lhs, rhs in
            let left = buckets[lhs]!
            let right = buckets[rhs]!

            if !trimmed.isEmpty {
                // Instant calculator / high-confidence answers always float to top
                if abs(left.topScore - right.topScore) > 40 {
                    return left.topScore > right.topScore
                }
            }
            if left.priority != right.priority {
                return left.priority > right.priority
            }
            if left.topScore != right.topScore {
                return left.topScore > right.topScore
            }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }

        return sortedSectionKeys.compactMap { title in
            guard let bucket = buckets[title], !bucket.items.isEmpty else { return nil }
            let sortedItems = bucket.items.sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            return CommandSection(
                id: title,
                title: title,
                priority: bucket.priority,
                items: sortedItems
            )
        }
    }
}
