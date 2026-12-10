import CoreLocation
import MapKit
import os

/// What she asked Maps to find. Parsed from her words only — no city or
/// business lists. A town is a constraint only when she said in/near/at.
struct LocationIntent: Equatable {
    var original: String
    var destination: String
    var statedArea: String?
    var isAddress: Bool

    /// Strings to send to Maps, shortest useful set first.
    var queries: [String] {
        var seen = Set<String>()
        var list: [String] = []
        func add(_ value: String) {
            let next = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !next.isEmpty, seen.insert(next.lowercased()).inserted else { return }
            list.append(next)
        }
        add(original)
        if let area = statedArea {
            add("\(destination) \(area)")
            add(destination)
        } else {
            add(destination)
        }
        let stripped = PlaceResolver.stripFillerWords(destination)
        add(stripped)
        return list
    }

    static func parse(_ query: String) -> LocationIntent {
        let original = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if PlaceResolver.isSpecificAddress(original) {
            return LocationIntent(original: original, destination: original, statedArea: nil, isAddress: true)
        }
        if let split = PlaceResolver.areaPrepositionSplit(from: original) {
            return LocationIntent(
                original: original,
                destination: split.place,
                statedArea: split.area,
                isAddress: PlaceResolver.isSpecificAddress(split.place)
            )
        }
        return LocationIntent(
            original: original,
            destination: PlaceResolver.stripFillerWords(original).isEmpty ? original : PlaceResolver.stripFillerWords(original),
            statedArea: nil,
            isAddress: false
        )
    }
}

enum LocationConfidence: Equatable {
    /// Safe to pin and route.
    case high
    /// Show 3–5 choices. Do not guess.
    case ambiguous
    /// Nothing usable.
    case weak
}

/// Search / score timings without coordinates or the typed query.
enum LocationSearchLog {
    static let logger = Logger(subsystem: "appenz.Scedra", category: "location")

    static func finish(
        elapsed: TimeInterval,
        hits: Int,
        options: Int,
        autoSelected: Bool,
        retries: Int
    ) {
        logger.info("search \(Int(elapsed * 1000))ms hits=\(hits) options=\(options) auto=\(autoSelected) retries=\(retries)")
    }
}

/// Decides which Maps hit is the place she named, and ranks the rest as choices.
/// Pure, so it can be tested without the network. No place names or word lists
/// live here — only name, address, city, and distance against what she typed.
enum PlacePicker {
    static let strongMatch = 650
    static let nearbyReach: CLLocationDistance = 40_000
    static let unanchoredMinimum = 800

    /// Starting weights (name / geo / address / category). Tuned with the
    /// picker tests — a wrong city must not beat the named restaurant.
    static let nameWeight = 350
    static let geoWeight = 250
    static let addressWeight = 250
    static let categoryWeight = 150

    static func reach(forScore score: Int) -> CLLocationDistance? {
        switch score {
        case 800...: return 300_000
        case strongMatch..<800: return 120_000
        case PlaceResolver.distinctiveMatchMinimum..<strongMatch: return 40_000
        default: return nil
        }
    }

    struct Scored {
        var hit: PlaceCandidate
        var score: Int
        var byName: Bool
        var distance: CLLocationDistance?
        var nameScore: Int = 0
        var geoScore: Int = 0
        var addressScore: Int = 0
    }

    static func scored(
        _ hits: [PlaceCandidate],
        query: String,
        anchors: [CLLocation],
        requiredArea: String? = nil
    ) -> [Scored] {
        let intent = LocationIntent.parse(query)
        let area = requiredArea ?? intent.statedArea
        let typed = compact(PlaceResolver.significantTokens(intent.destination).joined())
        let typedWhole = compact(intent.destination)
        return hits.map { hit in
            let name = compact(hit.name)
            let exact = !typed.isEmpty && (name == typed || name == typedWhole)
            var rawName = exact ? 1000 : PlaceResolver.distinctiveMatchScore(query: intent.destination, name: hit.name)
            if rawName < 800, isNearSpelling(name, of: typed) { rawName = 800 }
            let named = isTheWord(intent.destination, startOf: hit.name, score: rawName)
            let nameScore = named ? scale(rawName, onto: nameWeight) : 0
            let geoScore = geography(hit: hit, anchors: anchors, area: area)
            let addressScore = addressAgreement(hit: hit, query: intent.destination, area: area)
            let categoryScore = categoryPoints(hit: hit, nameScore: rawName)
            let total = nameScore + geoScore + addressScore + categoryScore
            return Scored(
                hit: hit,
                score: named ? max(rawName, total) : total,
                byName: named && rawName >= strongMatch,
                distance: anchors.map { hit.location.distance(from: $0) }.min(),
                nameScore: rawName,
                geoScore: geoScore,
                addressScore: addressScore
            )
        }
    }

    /// The one hit that is clearly the place, or nil when she should choose.
    static func pick(
        _ hits: [PlaceCandidate],
        query: String,
        anchors: [CLLocation],
        wholeNameOnly: Bool = false,
        requiredArea: String? = nil
    ) -> PlaceCandidate? {
        decide(hits, query: query, anchors: anchors, wholeNameOnly: wholeNameOnly, requiredArea: requiredArea).best
    }

    static func decide(
        _ hits: [PlaceCandidate],
        query: String,
        anchors: [CLLocation],
        wholeNameOnly: Bool = false,
        requiredArea: String? = nil
    ) -> (best: PlaceCandidate?, confidence: LocationConfidence, ranked: [Scored]) {
        let intent = LocationIntent.parse(query)
        let area = requiredArea ?? intent.statedArea
        let oneWord = PlaceResolver.significantTokens(intent.destination).count == 1
        let all = scored(hits, query: query, anchors: anchors, requiredArea: area)
        let options = ranked(hits, query: query, anchors: anchors, nearestFirst: true, requiredArea: area)
        let named = all.filter { entry in
            if entry.hit.isTransitOrParking, entry.nameScore < 1000 { return false }
            if let area, !satisfiesArea(entry.hit, area: area, distance: entry.distance) { return false }
            guard let distance = entry.distance else { return entry.nameScore >= unanchoredMinimum }
            guard var reach = reach(forScore: entry.nameScore) else { return false }
            if oneWord, entry.nameScore < 1000 { reach = min(reach, nearbyReach) }
            return distance <= reach
        }
        let strong = named.filter { $0.nameScore >= (wholeNameOnly ? 800 : strongMatch) }
        let pool = strong.filter(\.byName).isEmpty ? strong : strong.filter(\.byName)
        guard let nearest = pool.min(by: { ($0.distance ?? .greatestFiniteMagnitude) < ($1.distance ?? .greatestFiniteMagnitude) }) else {
            let confidence: LocationConfidence = options.contains(where: { $0.score > 0 }) ? .ambiguous : .weak
            return (nil, confidence, options)
        }
        guard isOneBusiness(pool.map(\.hit.name)) else {
            return (nil, .ambiguous, options)
        }
        let exact = pool
            .filter { $0.nameScore >= 1000 && ($0.distance ?? 0) <= (nearest.distance ?? 0) + 2_000 }
            .min(by: { ($0.distance ?? 0) < ($1.distance ?? 0) })
        let chosen = exact ?? nearest
        if oneWord, let word = PlaceResolver.significantTokens(intent.destination).first {
            let typed = compact(word)
            let closerOthers = all.contains { other in
                guard (other.distance ?? 0) < (chosen.distance ?? 0) else { return false }
                guard !isOneBusiness([other.hit.name, chosen.hit.name]) else { return false }
                return other.hit.name
                    .split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
                    .contains { compact(String($0)) == typed }
            }
            if closerOthers { return (nil, .ambiguous, options) }
        }
        if !isUnambiguousBranch(chosen, among: pool) {
            return (nil, .ambiguous, options)
        }
        return (chosen.hit, .high, options)
    }

    /// Same business nearby more than once: pick the local branch only when the
    /// next one is clearly farther. Two Subways on the same street stay a choice.
    static func isUnambiguousBranch(_ chosen: Scored, among pool: [Scored]) -> Bool {
        let others = pool.filter { $0.hit != chosen.hit }
        guard let next = others.min(by: { ($0.distance ?? 0) < ($1.distance ?? 0) }) else { return true }
        let close = chosen.distance ?? 0
        let far = next.distance ?? 0
        return far >= max(close * 2.5, close + 8_000)
    }

    static func isOneBusiness(_ names: [String]) -> Bool {
        let folded = names.map(compact).filter { !$0.isEmpty }
        guard let shortest = folded.min(by: { $0.count < $1.count }) else { return true }
        return folded.allSatisfy { $0.contains(shortest) }
    }

    static func ranked(
        _ hits: [PlaceCandidate],
        query: String,
        anchors: [CLLocation],
        nearestFirst: Bool = false,
        limit: Int = 5,
        requiredArea: String? = nil
    ) -> [Scored] {
        var seen = Set<String>()
        let unique = scored(hits, query: query, anchors: anchors, requiredArea: requiredArea).filter { entry in
            let name = entry.hit.name.lowercased()
            let spot = String(format: "%.3f,%.3f", entry.hit.latitude, entry.hit.longitude)
            let address = entry.hit.address.lowercased()
            guard seen.insert("\(name)|\(spot)").inserted else { return false }
            if !address.isEmpty, !seen.insert("\(name)|\(address)").inserted { return false }
            if let area = requiredArea ?? LocationIntent.parse(query).statedArea,
               !satisfiesArea(entry.hit, area: area, distance: entry.distance) {
                return entry.byName && (entry.distance ?? 0) <= 40_000
            }
            return (entry.distance ?? 0) <= 400_000 || entry.distance == nil
        }
        func tier(_ entry: Scored) -> Int {
            if entry.hit.isTransitOrParking { return 4 }
            if entry.byName { return 0 }
            if entry.score >= strongMatch { return 1 }
            if entry.score > 0 { return 2 }
            return 3
        }
        let byTier = unique.sorted { lhs, rhs in
            if tier(lhs) != tier(rhs) { return tier(lhs) < tier(rhs) }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return (lhs.distance ?? 0) < (rhs.distance ?? 0)
        }
        guard nearestFirst else { return Array(byTier.prefix(limit)) }
        let named = Array(byTier.filter { tier($0) <= 1 }.prefix(2))
        let rest = unique
            .filter { entry in !named.contains { $0.hit == entry.hit } }
            .sorted { ($0.distance ?? 0) < ($1.distance ?? 0) }
        return Array((named + rest).prefix(limit))
    }

    static func resembles(_ suggestion: String, typed: String) -> Bool {
        let a = compact(suggestion)
        let b = compact(typed)
        guard a.count >= 4, b.count >= 4 else { return false }
        guard Double(min(a.count, b.count)) / Double(max(a.count, b.count)) >= 0.8 else { return false }
        return bigramSimilarity(a, b) >= 0.75
    }

    static func isNearSpelling(_ name: String, of typed: String) -> Bool {
        guard name.count >= 6, typed.count >= 6 else { return false }
        guard Double(min(name.count, typed.count)) / Double(max(name.count, typed.count)) >= 0.85 else { return false }
        return bigramSimilarity(name, typed) >= 0.8
    }

    static func bigramSimilarity(_ a: String, _ b: String) -> Double {
        func bigrams(_ text: String) -> [String] {
            let chars = Array(text)
            guard chars.count >= 2 else { return [] }
            return (0..<(chars.count - 1)).map { String(chars[$0...($0 + 1)]) }
        }
        let left = bigrams(a)
        var right = bigrams(b)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let total = left.count + right.count
        var shared = 0
        for gram in left {
            if let index = right.firstIndex(of: gram) {
                shared += 1
                right.remove(at: index)
            }
        }
        return Double(2 * shared) / Double(total)
    }

    static func satisfiesArea(_ hit: PlaceCandidate, area: String, distance: CLLocationDistance?) -> Bool {
        let needle = compact(area)
        guard !needle.isEmpty else { return true }
        if compact(hit.city).contains(needle) || needle.contains(compact(hit.city)) && !hit.city.isEmpty { return true }
        if compact(hit.address).contains(needle) { return true }
        if compact(hit.name).contains(needle) { return true }
        if let distance { return distance <= 12_000 }
        return false
    }

    private static func isTheWord(_ query: String, startOf name: String, score: Int) -> Bool {
        let words = PlaceResolver.significantTokens(query)
        guard words.count == 1, let word = words.first else { return true }
        if score >= 1000 { return true }
        let typed = compact(word)
        let firstWord = name.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.first
        return compact(name) == typed || firstWord.map { compact(String($0)) == typed } == true
    }

    private static func scale(_ raw: Int, onto weight: Int) -> Int {
        min(weight, Int((Double(min(raw, 1000)) / 1000.0) * Double(weight)))
    }

    private static func geography(hit: PlaceCandidate, anchors: [CLLocation], area: String?) -> Int {
        let distance = anchors.map { hit.location.distance(from: $0) }.min()
        if let area {
            return satisfiesArea(hit, area: area, distance: distance) ? geoWeight : 0
        }
        guard let distance else { return geoWeight / 5 }
        switch distance {
        case ..<5_000: return geoWeight
        case ..<15_000: return Int(Double(geoWeight) * 0.8)
        case ..<40_000: return Int(Double(geoWeight) * 0.6)
        case ..<120_000: return Int(Double(geoWeight) * 0.3)
        default: return geoWeight / 10
        }
    }

    private static func addressAgreement(hit: PlaceCandidate, query: String, area: String?) -> Int {
        var points = 0
        if let area, satisfiesArea(hit, area: area, distance: nil) {
            points += addressWeight
        } else {
            let tokens = PlaceResolver.significantTokens(query).filter { $0.count >= 4 }
            let hay = compact(hit.address + hit.city)
            let hits = tokens.filter { hay.contains(compact($0)) }.count
            if !tokens.isEmpty {
                points += Int((Double(hits) / Double(tokens.count)) * Double(addressWeight / 2))
            }
        }
        return min(addressWeight, points)
    }

    private static func categoryPoints(hit: PlaceCandidate, nameScore: Int) -> Int {
        if hit.isTransitOrParking { return nameScore >= 1000 ? categoryWeight / 2 : 0 }
        return nameScore >= strongMatch ? categoryWeight : categoryWeight / 2
    }

    private static func compact(_ text: String) -> String {
        text.lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// Apple Maps search-bar autocomplete. Completions are not destinations until
/// `MKLocalSearch` turns one into a map item.
final class PlaceSuggestions: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var waiter: CheckedContinuation<[MKLocalSearchCompletion], Never>?

    func completions(
        for query: String,
        near center: CLLocation?,
        radius: CLLocationDistance
    ) async -> [MKLocalSearchCompletion] {
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address]
        if let center {
            completer.region = PlaceResolver.localSearchRegion(around: center, radius: radius)
        }
        return await withCheckedContinuation { continuation in
            waiter = continuation
            completer.queryFragment = query
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.finish([])
            }
        }
    }

    func titles(for query: String, near center: CLLocation, radius: CLLocationDistance) async -> [String] {
        await completions(for: query, near: center, radius: radius).map(\.title)
    }

    private func finish(_ results: [MKLocalSearchCompletion]) {
        waiter?.resume(returning: results)
        waiter = nil
        completer.cancel()
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        guard !results.isEmpty else { return }
        Task { @MainActor in self.finish(results) }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.finish([]) }
    }
}

typealias LocationResolver = PlaceResolver
