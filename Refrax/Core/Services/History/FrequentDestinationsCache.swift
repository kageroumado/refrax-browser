import Foundation

/// In-memory cache of frequently visited domains for fast URL suggestions.
///
/// `FrequentDestinationsCache` aggregates visits by domain to provide quick,
/// relevant suggestions in the CommandLens. Unlike `HistoryEntry` which tracks
/// individual page visits, this cache groups by domain and ranks by frequency.
///
/// ## Performance
///
/// - Pre-computes lowercase search text for O(1) filtering
/// - Uses lazy evaluation with early termination in search
/// - Limits results to avoid excessive UI rendering
///
/// ## Usage
///
/// ```swift
/// let cache = FrequentDestinationsCache()
///
/// // Record visits from browsing
/// cache.recordVisit(url: url, title: pageTitle, spaceID: space.id)
///
/// // Search for suggestions
/// let matches = cache.search(query: "git", in: scope)
/// ```
///
/// ## Rebuild from History
///
/// On app launch, rebuild the cache from persisted history entries:
///
/// ```swift
/// cache.rebuild(from: maintenanceActor.fetchRecentEntriesForFrequentDestinations())
/// ```
final class FrequentDestinationsCache {
    // MARK: - Properties

    /// Maximum number of destinations to keep in cache
    private let maxCacheSize: Int

    /// Cache of frequent destinations, sorted by visit frequency
    private var destinations: [CachedDestination] = []

    /// Domain to index lookup for O(1) updates
    private var domainIndex: [String: Int] = [:]

    // MARK: - Initialization

    init(maxCacheSize: Int = 100) {
        self.maxCacheSize = maxCacheSize
    }

    // MARK: - Public Methods

    /// Add or update a destination in the cache.
    func recordVisit(url: URL, title: String?, spaceID: UUID?) {
        let domain = url.host ?? url.absoluteString

        if let index = domainIndex[domain] {
            destinations[index].visitCount += 1
            destinations[index].lastVisited = Date()
            destinations[index].spaceIDs.insert(spaceID)
            if let title {
                destinations[index].updateDisplayTitle(title)
            }
        } else {
            let destination = CachedDestination(
                domain: domain,
                url: url,
                displayTitle: title ?? domain,
                spaceIDs: [spaceID],
            )
            destinations.append(destination)
            domainIndex[domain] = destinations.count - 1
        }

        sortAndTrim()
    }
    
    /// Search for destinations matching a query.
    ///
    /// Uses pre-computed lowercase search text for efficient matching without
    /// repeated string allocations.
    ///
    /// - Parameters:
    ///   - query: Search query to match against domain and title.
    ///   - scope: The spaces whose visits count.
    /// - Returns: Matching destinations, limited to 20 results.
    func search(query: String, in scope: HistoryScope) -> [CachedDestination] {
        guard !query.isEmpty else { return Array(destinations.lazy.filter { $0.wasVisited(in: scope) }.prefix(10)) }

        let lowercasedQuery = query.lowercased()

        return destinations
            .lazy
            .filter { $0.wasVisited(in: scope) && $0.searchText.contains(lowercasedQuery) }
            .prefix(20)
            .map(\.self)
    }
    
    /// Get top N most visited destinations
    func topDestinations(limit: Int = 10) -> [CachedDestination] {
        Array(destinations.prefix(limit))
    }
    
    /// Clear all cached destinations
    func clear() {
        destinations.removeAll()
        domainIndex.removeAll()
    }

    /// Returns base domains matching a query where the cached URL has a non-trivial path.
    ///
    /// This identifies domains where the user has visited subpages (e.g.,
    /// `github.com/user/repo`) but not the root domain (`github.com`).
    /// Used by ``BaseDomainSynthesisProvider`` to suggest root domain navigation.
    ///
    /// - Parameters:
    ///   - query: Search query to match against domain names.
    ///   - scope: The spaces whose visits count.
    /// - Returns: Tuples of (domain, URL) for matching domains with subpage visits only.
    func baseDomainSuggestions(query: String, in scope: HistoryScope) -> [(domain: String, url: URL)] {
        guard !query.isEmpty else { return [] }

        let lowercased = query.lowercased()

        return destinations
            .lazy
            .filter { destination in
                let path = destination.url.path
                let hasSubpagePath = !path.isEmpty && path != "/"
                return hasSubpagePath && destination.wasVisited(in: scope) && destination.domain.lowercased().contains(lowercased)
            }
            .prefix(5)
            .map { (domain: $0.domain, url: $0.url) }
    }

    /// Rebuilds the cache, grouping visits by domain.
    ///
    /// Takes transferable data because `@Model` objects can't cross from the background
    /// actor that reads history.
    func rebuild(from visits: [FrequentDestinationData]) {
        var byDomain: [String: CachedDestination] = [:]

        for visit in visits where byDomain[visit.domain]?.add(visit) == nil {
            byDomain[visit.domain] = CachedDestination(
                domain: visit.domain,
                url: visit.url,
                displayTitle: visit.title ?? visit.domain,
                lastVisited: visit.visitedAt,
                spaceIDs: [visit.spaceID],
            )
        }

        destinations = Array(byDomain.values)
        sortAndTrim()
    }

    // MARK: - Private Methods

    /// Sort destinations by visit frequency and trim to max size.
    ///
    /// After sorting, rebuilds the domain index since array positions change.
    private func sortAndTrim() {
        destinations.sort { lhs, rhs in
            if lhs.visitCount != rhs.visitCount {
                return lhs.visitCount > rhs.visitCount
            }
            return lhs.lastVisited > rhs.lastVisited
        }

        if destinations.count > maxCacheSize {
            destinations = Array(destinations.prefix(maxCacheSize))
        }

        rebuildDomainIndex()
    }

    /// Rebuilds the domain-to-index lookup after sorting.
    private func rebuildDomainIndex() {
        domainIndex.removeAll(keepingCapacity: true)
        for (index, destination) in destinations.enumerated() {
            domainIndex[destination.domain] = index
        }
    }
}

// MARK: - CachedDestination

/// A frequently visited destination stored in memory.
///
/// Pre-computes lowercase search text for efficient filtering without repeated
/// string allocations during search operations.
struct CachedDestination: Identifiable {
    let id = UUID()
    let domain: String
    let url: URL
    private(set) var displayTitle: String
    var visitCount: Int
    var lastVisited: Date

    /// The spaces the domain was visited in; `nil` stands for favorites and imported history.
    var spaceIDs: Set<UUID?>

    /// Pre-computed lowercase search text for efficient filtering.
    private(set) var searchText: String

    init(
        domain: String,
        url: URL,
        displayTitle: String,
        visitCount: Int = 1,
        lastVisited: Date = Date(),
        spaceIDs: Set<UUID?>,
    ) {
        self.domain = domain
        self.url = url
        self.displayTitle = displayTitle
        self.visitCount = visitCount
        self.lastVisited = lastVisited
        self.spaceIDs = spaceIDs
        self.searchText = Self.buildSearchText(domain: domain, displayTitle: displayTitle)
    }

    /// Whether any visit to the domain was made in a scope.
    func wasVisited(in scope: HistoryScope) -> Bool {
        spaceIDs.contains { scope.contains($0) }
    }

    /// Counts another visit to the domain.
    mutating func add(_ visit: FrequentDestinationData) {
        visitCount += 1
        lastVisited = max(lastVisited, visit.visitedAt)
        spaceIDs.insert(visit.spaceID)
        if let title = visit.title, title != displayTitle {
            updateDisplayTitle(title)
        }
    }

    /// Updates display title and rebuilds search text.
    mutating func updateDisplayTitle(_ newTitle: String) {
        displayTitle = newTitle
        searchText = Self.buildSearchText(domain: domain, displayTitle: newTitle)
    }

    private static func buildSearchText(domain: String, displayTitle: String) -> String {
        "\(domain.lowercased()) \(displayTitle.lowercased())"
    }
}

// MARK: - Scoring

extension CachedDestination {
    /// Calculate a relevance score for ranking (frequency + recency)
    var relevanceScore: Double {
        let frequencyScore = Double(visitCount)
        let recencyScore = max(0, 1.0 - lastVisited.timeIntervalSinceNow / (86_400 * 30)) // Decay over 30 days
        return frequencyScore * 0.7 + recencyScore * 0.3
    }
}
