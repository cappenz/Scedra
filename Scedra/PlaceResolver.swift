import CoreLocation
import MapKit

struct ResolvedPlace: Equatable {
    let name: String
    let address: String
    let latitude: Double?
    let longitude: Double?
    var caption: String = ScedraString("Nearby match")

    var displayLine: String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return name }
        return "\(name) · \(trimmed)"
    }

    /// A label without a pin is not a hit — callers must keep retrying Maps.
    var hasUsablePin: Bool {
        guard let latitude, let longitude else { return false }
        let pin = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(pin)
    }
}

struct PlaceAreaSplit: Equatable {
    let place: String
    let area: String
}

/// Where a generic (no named-area) POI is searched from. Named-area queries ignore this.
enum PlaceSearchOriginPolicy: Equatable {
    /// "mcdonalds menlo park" — search that area only, never Home or GPS.
    case namedArea
    /// Generic "mcdonalds" nearest to Home — when Search from is Home, or no pin.
    case home
    /// Generic POI nearest to the current / last-known pin ("closest to me").
    case currentLocation
}

/// A Maps hit the distinctive-name picker can score without EventKit / MKMapItem.
struct PlaceCandidate: Equatable {
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    /// Locality from Maps, when it sent one. Used to honor a city she named.
    var city: String = ""
    /// Bus stops and parking lots borrow the name of the place they serve.
    var isTransitOrParking = false

    var location: CLLocation {
        CLLocation(latitude: latitude, longitude: longitude)
    }

    func asResolvedPlace(caption: String) -> ResolvedPlace {
        ResolvedPlace(
            name: name.isEmpty ? address : name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            caption: caption
        )
    }
}

/// Ordered strategy for one location query, built before any network call so it can be tested.
struct PlaceSearchPlan: Equatable {
    /// Always searched as a whole phrase first — "westwind community barn", not "westwind".
    var fullPhrase: String
    var areaCandidates: [PlaceAreaSplit]
    /// True only for "brand + area" ("mcdonalds menlo park") or an explicit "in/near <area>".
    /// Those must never fall back to the user or home pin.
    var prefersNamedArea: Bool
    /// Multi-word proper names get a much wider search and an unscoped last resort.
    var isDistinctiveVenue: Bool

    /// Named area still wins. Home-first for a generic POI only when Search from is
    /// Home, or there is no current/last-known pin.
    /// Named-area queries must not fall back to Home / last-known / the US blob.
    var allowsUnscopedFallback: Bool { !prefersNamedArea }

    func originPolicy(
        homeAddressIsSet: Bool,
        searchFrom: PlaceSearchFrom = .currentLocation,
        hasLocationPin: Bool = false
    ) -> PlaceSearchOriginPolicy {
        if prefersNamedArea { return .namedArea }
        if searchFrom == .home {
            return homeAddressIsSet ? .home : .currentLocation
        }
        if hasLocationPin { return .currentLocation }
        return homeAddressIsSet ? .home : .currentLocation
    }
}

/// One answer she can tap: the place, and how far it is from Home / her location.
struct PlaceOption: Identifiable, Equatable {
    var place: ResolvedPlace
    var meters: CLLocationDistance?

    var id: String {
        "\(place.name)|\(place.latitude ?? 0),\(place.longitude ?? 0)"
    }
}

/// `best` is set only when one hit is clearly the place. `options` are the
/// closest answers either way, so she can correct a pick or choose when unsure.
struct PlaceLookup: Equatable {
    var best: ResolvedPlace?
    var options: [PlaceOption]

    static let empty = PlaceLookup(best: nil, options: [])
}

/// Finds the place she named near Home / her location. Nothing about places is
/// built in — only her saved addresses, what she picked before, and Apple Maps.
/// Requests When In Use location only while resolving — never at launch.
final class PlaceResolver {
    static let homeAddressKey = "scedra.homeAddress"

    /// Region sizes (edge to edge) for MKLocalSearch. Maps ranks by prominence
    /// inside the region, so a huge region buries the branch down the street —
    /// at 40 km "starbucks" from Palo Alto came back as Sunnyvale stores only.
    static let nearSearchRadiusMeters: CLLocationDistance = 6_000
    static let localSearchRadiusMeters: CLLocationDistance = 40_000
    static let wideSearchRadiusMeters: CLLocationDistance = 300_000
    static let geocodeHintRadiusMeters: CLLocationDistance = 100_000

    private let locationProvider = LocationProvider()

    /// The clear match, or nil when there is none — nil means "no drive time",
    /// a wrong pin is worse than none. `allowLiveGPS` is kept for callers; the
    /// search never waits on a live fix.
    func resolve(_ query: String, allowLiveGPS: Bool = false) async -> ResolvedPlace? {
        await lookup(query, track: false).best
    }

    /// Tasks and calendar backfill share this path.
    func resolveWithoutLiveGPS(_ query: String) async -> ResolvedPlace? {
        await resolve(query)
    }

    /// Saved places, then what she picked before, then a street address, then
    /// a name search around her. "Not this one?" passes `ignoringMemory` so she
    /// sees fresh choices instead of the same remembered pick.
    func lookup(_ query: String, ignoringMemory: Bool = false, track: Bool = true) async -> PlaceLookup {
        lookupGeneration += 1
        let generation = lookupGeneration
        let started = Date()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldTrack = track && !trimmed.isEmpty
        if shouldTrack { AnalyticsManager.locationSearchStarted() }
        let result = await performLookup(query, ignoringMemory: ignoringMemory)
        guard generation == lookupGeneration else {
            if shouldTrack {
                AnalyticsManager.locationSearchFailed(
                    category: "cancelled",
                    durationMs: Int(Date().timeIntervalSince(started) * 1000)
                )
            }
            return .empty
        }
        if shouldTrack {
            let durationMs = Int(Date().timeIntervalSince(started) * 1000)
            if result.best == nil, result.options.isEmpty {
                AnalyticsManager.locationSearchFailed(category: "no_match", durationMs: durationMs)
            } else {
                AnalyticsManager.locationSearchCompleted(
                    found: result.best != nil,
                    optionCount: result.options.count,
                    durationMs: durationMs,
                    autoSelected: result.best != nil
                )
            }
        }
        LocationSearchLog.finish(
            elapsed: Date().timeIntervalSince(started),
            hits: result.options.count,
            options: result.options.count,
            autoSelected: result.best != nil,
            retries: 0
        )
        return result
    }

    private var lookupGeneration = 0

    private func performLookup(_ query: String, ignoringMemory: Bool) async -> PlaceLookup {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        let intent = LocationIntent.parse(trimmed)
        if !ignoringMemory, let saved = await resolvedSavedPlace(matching: trimmed), saved.hasUsablePin {
            return PlaceLookup(best: saved, options: [PlaceOption(place: saved, meters: nil)])
        }
        let area = await statedAreaConstraint(for: intent)
        let anchors = await searchAnchors(for: trimmed, area: area)
        if !ignoringMemory, let remembered = rememberedPlace(matching: trimmed, near: anchors.points) {
            let option = PlaceOption(place: remembered, meters: Self.meters(to: remembered, from: anchors.points))
            return PlaceLookup(best: remembered, options: [option])
        }
        if intent.isAddress, let place = await resolvedAddress(trimmed) {
            return PlaceLookup(best: place, options: [PlaceOption(place: place, meters: Self.meters(to: place, from: anchors.points))])
        }
        var options: [PlaceOption] = []
        for phrase in Self.resolutionPhrases(for: trimmed) {
            let found = await searchedPlace(phrase, anchors: anchors, area: area)
            if found.best != nil { return found }
            if options.isEmpty { options = found.options }
        }
        return PlaceLookup(best: nil, options: options)
    }

    /// She tapped this answer for this text. Next time the same text goes
    /// straight there (while she is in the same area).
    func rememberChoice(_ place: ResolvedPlace, for query: String) {
        PlaceMemory.rememberChoice(
            query: query,
            location: place.displayLine,
            latitude: place.latitude,
            longitude: place.longitude
        )
    }

    /// Where "near" is measured from: an area she named ("coffee in menlo
    /// park"), otherwise her location and Home in the Search-from order.
    struct SearchAnchors {
        var points: [CLLocation]
        var caption: String
    }

    private func searchAnchors(
        for query: String,
        area: (name: String, center: CLLocation)? = nil
    ) async -> SearchAnchors {
        if let area {
            return SearchAnchors(points: [area.center], caption: ScedraString("Near \(Self.displayArea(area.name))"))
        }
        await primeSearchLocationIfNeeded()
        let home = await geocodedHome()
        let lastKnown = locationProvider.lastKnownForSearch()
        let homeFirst = PlaceSearchFrom.resolved() == .home || lastKnown == nil
        let ordered = homeFirst ? [home, lastKnown] : [lastKnown, home]
        var points: [CLLocation] = []
        for point in ordered.compactMap({ $0 }) where !points.contains(where: { $0.distance(from: point) < 5_000 }) {
            points.append(point)
        }
        let caption = homeFirst && home != nil ? ScedraString("Near home") : ScedraString("Nearby match")
        return SearchAnchors(points: points, caption: caption)
    }

    /// Only an explicit in/near/at is a town before Maps runs.
    private func statedAreaConstraint(for intent: LocationIntent) async -> (name: String, center: CLLocation)? {
        guard let area = intent.statedArea, let center = await geocodedArea(area) else { return nil }
        return (area, center)
    }

    /// A trailing span that geocodes as a real locality ("Nobu Palo Alto").
    /// Never invented from a list — if Maps does not call it a town, it is not one.
    private func inferredTrailingArea(for query: String) async -> (name: String, center: CLLocation)? {
        let intent = LocationIntent.parse(query)
        guard !intent.isAddress, intent.statedArea == nil else { return nil }
        let tokens = query.split { $0.isWhitespace }.map(String.init)
        guard tokens.count >= 3 else { return nil }
        for count in [2, 3] where tokens.count > count {
            let tail = tokens.suffix(count).joined(separator: " ")
            let head = tokens.dropLast(count).joined(separator: " ")
            guard !head.isEmpty else { continue }
            if let center = await geocodedArea(tail) {
                return (tail, center)
            }
        }
        return nil
    }

    /// Preference search + autocomplete together, then one broaden if needed.
    /// An explicit town uses a required region; otherwise the region is only a hint
    /// so an appointment in another city is still findable.
    private func searchedPlace(
        _ phrase: String,
        anchors: SearchAnchors,
        area: (name: String, center: CLLocation)?
    ) async -> PlaceLookup {
        let intent = LocationIntent.parse(phrase)
        var requiredArea = area?.name
        var seen: [PlaceCandidate] = []
        var retries = 0

        func result(best: PlaceCandidate?) -> PlaceLookup {
            let ranked = PlacePicker.ranked(
                seen,
                query: phrase,
                anchors: anchors.points,
                nearestFirst: best == nil,
                requiredArea: requiredArea
            )
            var options = ranked.map { entry in
                PlaceOption(place: entry.hit.asResolvedPlace(caption: anchors.caption), meters: entry.distance)
            }
            if let best {
                options.removeAll { $0.place.latitude == best.latitude && $0.place.longitude == best.longitude }
                let meters = anchors.points.map { best.location.distance(from: $0) }.min()
                options.insert(PlaceOption(place: best.asResolvedPlace(caption: anchors.caption), meters: meters), at: 0)
                options = Array(options.prefix(5))
            }
            return PlaceLookup(best: best?.asResolvedPlace(caption: anchors.caption), options: options)
        }
        func decide(wholeNameOnly: Bool = false) -> (best: PlaceCandidate?, confidence: LocationConfidence) {
            let decision = PlacePicker.decide(
                seen,
                query: phrase,
                anchors: anchors.points,
                wholeNameOnly: wholeNameOnly,
                requiredArea: requiredArea
            )
            return (decision.best, decision.confidence)
        }

        let primary = area?.center ?? anchors.points.first
        let required = area != nil
        let firstQuery = intent.queries.first ?? phrase

        async let localHits: [PlaceCandidate] = searchHits(
            firstQuery,
            near: primary,
            radius: primary == nil ? nil : Self.localSearchRadiusMeters,
            regionRequired: required
        )
        async let completions: [MKLocalSearchCompletion] = {
            guard let primary else { return [] }
            return await PlaceSuggestions().completions(
                for: firstQuery,
                near: primary,
                radius: Self.localSearchRadiusMeters
            )
        }()
        seen += await localHits
        retries += 1
        var first = decide(wholeNameOnly: true)
        if first.confidence == .high { return result(best: first.best) }

        let suggestions = await completions
        for completion in suggestions.prefix(3) where PlacePicker.resembles(completion.title, typed: intent.destination)
            || PlacePicker.resembles(completion.title, typed: phrase) {
            seen += await resolveCompletion(completion)
            retries += 1
        }
        first = decide(wholeNameOnly: true)
        if first.confidence == .high { return result(best: first.best) }

        if seen.count < 3, let extra = intent.queries.dropFirst().first {
            seen += await searchHits(
                extra,
                near: primary,
                radius: primary == nil ? nil : Self.localSearchRadiusMeters,
                regionRequired: required
            )
            retries += 1
            first = decide(wholeNameOnly: true)
            if first.confidence == .high { return result(best: first.best) }
        }

        if first.confidence != .high, area == nil, let inferred = await inferredTrailingArea(for: phrase) {
            requiredArea = inferred.name
            seen += await searchHits(
                intent.destination,
                near: inferred.center,
                radius: Self.localSearchRadiusMeters,
                regionRequired: true
            )
            retries += 1
            first = decide(wholeNameOnly: true)
            if first.confidence == .high { return result(best: first.best) }
        }

        if first.confidence != .high {
            seen += await searchHits(
                firstQuery,
                near: primary,
                radius: primary == nil ? nil : Self.wideSearchRadiusMeters,
                regionRequired: false
            )
            retries += 1
        }
        if seen.isEmpty {
            seen += await geocodedLandmarks(phrase)
        }
        _ = retries
        let final = decide(wholeNameOnly: false)
        return result(best: final.confidence == .high ? final.best : nil)
    }

    private func resolveCompletion(_ completion: MKLocalSearchCompletion) async -> [PlaceCandidate] {
        let request = MKLocalSearch.Request(completion: completion)
        let items = (try? await Self.mapItems(for: request)) ?? []
        return items.compactMap(Self.candidate(from:))
    }

    /// The geocoder knows landmarks ("Stanford Stadium") that POI search can miss.
    /// It also turns "five guys" into "5 Guy Pl", so the picker still needs the name.
    private func geocodedLandmarks(_ phrase: String) async -> [PlaceCandidate] {
        guard let marks = try? await geocodeMarks(phrase) else { return [] }
        return marks.compactMap { mark -> PlaceCandidate? in
            guard let location = mark.location else { return nil }
            return PlaceCandidate(
                name: mark.areasOfInterest?.first ?? mark.name ?? "",
                address: Self.shortAddress(MKPlacemark(placemark: mark)),
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
        }
    }

    private func searchHits(
        _ query: String,
        near center: CLLocation?,
        radius: CLLocationDistance?,
        resultTypes: MKLocalSearch.ResultType = [.pointOfInterest, .address],
        regionRequired: Bool = false
    ) async -> [PlaceCandidate] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = resultTypes
        if let center, let radius {
            request.region = Self.localSearchRegion(around: center, radius: radius)
            // Required only when she named the town. Otherwise a CA phone must
            // still find a NY appointment.
            if regionRequired {
                request.regionPriority = .required
            }
        }
        let items = (try? await Self.mapItems(for: request)) ?? []
        return items.compactMap(Self.candidate(from:))
    }

    private static func meters(to place: ResolvedPlace, from anchors: [CLLocation]) -> CLLocationDistance? {
        guard let latitude = place.latitude, let longitude = place.longitude else { return nil }
        let pin = CLLocation(latitude: latitude, longitude: longitude)
        return anchors.map { pin.distance(from: $0) }.min()
    }

    /// With no Home and no recent pin there is nothing to search around. One fix
    /// (only if location is already allowed) is remembered for a week, so later
    /// searches start near her.
    private func primeSearchLocationIfNeeded() async {
        guard !Self.triedPrimingSearchLocation,
              locationProvider.lastKnownForSearch() == nil,
              await geocodedHome() == nil
        else { return }
        Self.triedPrimingSearchLocation = true
        _ = await locationProvider.fixIfAlreadyAuthorized()
    }

    private static var triedPrimingSearchLocation = false

    /// One Maps search. Repeats within a session reuse the answer, and a
    /// throttled request is retried once — a busy day of events used to hit
    /// Apple's limit and come back empty for everything after.
    static func mapItems(for request: MKLocalSearch.Request) async throws -> [MKMapItem] {
        let key = searchCacheKey(for: request)
        if let cached = searchCache[key] { return cached }
        let items: [MKMapItem]
        do {
            items = try await MKLocalSearch(request: request).start().mapItems
        } catch let error as MKError where error.code == .loadingThrottled || error.code == .serverFailure {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            items = try await MKLocalSearch(request: request).start().mapItems
        }
        if !items.isEmpty {
            searchCache[key] = items
        }
        return items
    }

    private static var searchCache: [String: [MKMapItem]] = [:]

    private static func searchCacheKey(for request: MKLocalSearch.Request) -> String {
        let region = request.region
        return String(
            format: "%@|%.3f,%.3f|%.0f|%d|%d",
            folded(request.naturalLanguageQuery ?? ""),
            region.center.latitude,
            region.center.longitude,
            region.span.latitudeDelta * 1000,
            request.regionPriority == .required ? 1 : 0,
            Int(request.resultTypes.rawValue)
        )
    }

    /// The whole phrase first, then shorter trailing spans. When she said
    /// "horse show westwind community barn" with no "at", the leading words may be
    /// the title; dropping them is the only way to reach the venue.
    static func resolutionPhrases(for query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var phrases = [trimmed]
        if let split = areaPrepositionSplit(from: trimmed) {
            // "coffee in menlo park" stays pinned to Menlo Park, never becomes
            // "menlo park". "dinner at subway" is at Subway.
            if trimmed.range(of: #"(?i)\s+at\s+"#, options: .regularExpression) != nil {
                phrases.append(split.area)
            }
            phrases.append(split.place)
            return phrases
        }
        let tokens = trimmed.split { $0.isWhitespace }.map(String.init)
        // Three words are a venue name ("westwind community barn"), not a title plus a
        // venue — carving those up is what broke the search in the first place.
        guard tokens.count >= 4 else { return phrases }
        // Two dropped words covers "horse show ...". Beyond that the tail is no longer
        // recognisably the thing she named.
        for dropped in 1...min(2, tokens.count - 3) {
            phrases.append(tokens.dropFirst(dropped).joined(separator: " "))
        }
        return phrases
    }

    /// Street / "Name · Address" → a pin. Does not wait on GPS.
    private func resolvedAddress(_ query: String) async -> ResolvedPlace? {
        for candidate in Self.addressLookupCandidates(from: query) {
            if let place = await geocodedResolvedAddress(candidate, fallbackName: query) {
                return place
            }
        }
        // The geocoder missed. Maps' own top address hit near her, never the
        // nearest random POI — that is how a street turned into a coffee shop.
        let anchors = await searchAnchors(for: query).points
        for candidate in Self.addressLookupCandidates(from: query) {
            for center in anchors.isEmpty ? [nil] : anchors.map(Optional.some) {
                let hits = await searchHits(
                    candidate,
                    near: center,
                    radius: center == nil ? nil : Self.wideSearchRadiusMeters,
                    resultTypes: .address
                )
                if let hit = hits.first(where: { hit in
                    anchors.isEmpty || anchors.contains { hit.location.distance(from: $0) <= 300_000 }
                }) {
                    return hit.asResolvedPlace(caption: ScedraString("Address"))
                }
            }
        }
        return nil
    }

    /// "McDonald's · 165 University Ave" looks up the street first.
    static func addressLookupCandidates(from query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let range = trimmed.range(of: " · ") else { return [trimmed] }
        let name = String(trimmed[..<range.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let address = String(trimmed[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [String] = []
        var seen = Set<String>()
        for item in [address, trimmed, name] where !item.isEmpty {
            if seen.insert(item.lowercased()).inserted {
                candidates.append(item)
            }
        }
        return candidates
    }

    /// Last-known, then Home. Empty/throw on one region retries the next — a
    /// stale GPS pin must not be the only hint.
    static func geocodeRegionCenters(lastKnown: CLLocation?, home: CLLocation?) -> [CLLocation] {
        var centers: [CLLocation] = []
        for location in [lastKnown, home].compactMap({ $0 })
        where !centers.contains(where: { $0.distance(from: location) < 1 }) {
            centers.append(location)
        }
        return centers
    }

    static func localSearchRegion(
        around center: CLLocation,
        radius: CLLocationDistance
    ) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: center.coordinate,
            latitudinalMeters: radius,
            longitudinalMeters: radius
        )
    }

    /// Settings Home, geocoded. Nil when the address is empty or Maps cannot place it.
    func geocodedHomeLocation() async -> CLLocation? {
        await geocodedHome()
    }

    /// A named extra address from Settings (work, school, …).
    func geocodedSavedPlace(matching query: String) async -> CLLocation? {
        guard let place = ProfileDetailsStore.place(matching: query) else { return nil }
        return await geocodedAddress(place.address)
    }

    func resolvedSavedPlace(matching query: String) async -> ResolvedPlace? {
        guard let place = ProfileDetailsStore.place(matching: query) else { return nil }
        let caption = ScedraString("Saved \(place.label)")
        if let location = await geocodedAddress(place.address) {
            return ResolvedPlace(
                name: place.label,
                address: place.address,
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                caption: caption
            )
        }
        // A failed geocode must not return a pinless hit — that poisoned retries.
        if let mapped = await resolvedAddress(place.address), mapped.hasUsablePin {
            return ResolvedPlace(
                name: place.label,
                address: mapped.address.isEmpty ? place.address : mapped.address,
                latitude: mapped.latitude,
                longitude: mapped.longitude,
                caption: caption
            )
        }
        return nil
    }

    /// What she picked or saved for this exact text before — only while she is
    /// near it, so a remembered branch does not follow her to another city.
    private func rememberedPlace(matching query: String, near anchors: [CLLocation]) -> ResolvedPlace? {
        guard let remembered = PlaceMemory.place(forQuery: query),
              let place = Self.resolvedPlace(fromRemembered: remembered),
              let latitude = place.latitude,
              let longitude = place.longitude
        else { return nil }
        let pin = CLLocation(latitude: latitude, longitude: longitude)
        guard anchors.isEmpty || anchors.contains(where: { pin.distance(from: $0) <= PlacePicker.nearbyReach }) else {
            return nil
        }
        return place
    }

    static func resolvedPlace(fromRemembered remembered: RememberedPlace) -> ResolvedPlace? {
        guard let latitude = remembered.latitude, let longitude = remembered.longitude else {
            return nil
        }
        let line = remembered.location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        let parts = line.split(separator: "·", maxSplits: 1).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let name = parts.first ?? line
        let address = parts.count > 1 ? parts[1] : ""
        return ResolvedPlace(
            name: name,
            address: address,
            latitude: latitude,
            longitude: longitude,
            caption: ScedraString("Remembered")
        )
    }

    func geocodedAddress(_ address: String) async -> CLLocation? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try? await geocodeMarks(trimmed).first?.location
    }

    /// Origin for Review drive estimates: current/last-known when that setting is on.
    func travelOrigin() async -> CLLocation? {
        await resolvedTravelOrigin()?.location
    }

    struct TravelOriginPin {
        var location: CLLocation
        var fromHome: Bool
    }

    func resolvedTravelOrigin() async -> TravelOriginPin? {
        let home = await geocodedHome()
        let searchFrom = PlaceSearchFrom.resolved()
        let lastKnown = locationProvider.lastKnownForSearch()
        // Always read Core Location (When In Use) when we may route from here.
        let current = searchFrom == .currentLocation
            ? await locationProvider.currentFix()
            : (home == nil ? await locationProvider.currentFix() : nil)
        let trustCurrent = TravelEstimator.shouldTrustCurrentFix(
            homeAddressIsSet: home != nil,
            isSimulator: false,
            searchFrom: searchFrom
        )
        guard let pin = TravelEstimator.preferredOrigin(
            current: current,
            home: home,
            currentIsTrusted: trustCurrent && current != nil,
            lastKnown: lastKnown,
            searchFrom: searchFrom
        ) else { return nil }
        return travelOriginPin(pin, home: home)
    }

    /// Home / last-known region for calendar backfill. Does not wait on a live GPS fix.
    func resolvedSearchOrigin() async -> TravelOriginPin? {
        let home = await geocodedHome()
        let lastKnown = locationProvider.lastKnownForSearch()
        let searchFrom = PlaceSearchFrom.resolved()
        guard let pin = TravelEstimator.preferredOrigin(
            current: nil,
            home: home,
            currentIsTrusted: false,
            lastKnown: lastKnown,
            searchFrom: searchFrom
        ) else { return nil }
        return travelOriginPin(pin, home: home)
    }

    private func travelOriginPin(_ pin: CLLocation, home: CLLocation?) -> TravelOriginPin {
        let fromHome = home.map {
            $0.coordinate.latitude == pin.coordinate.latitude
                && $0.coordinate.longitude == pin.coordinate.longitude
        } ?? false
        return TravelOriginPin(location: pin, fromHome: fromHome)
    }

    /// A nil Home pin must not be cached — the next appear has to retry geocode.
    static func shouldRememberHomePin(_ location: CLLocation?) -> Bool {
        location != nil
    }

    /// Settings Home has a typed address. Geocoding may still fail; the policy still prefers Home.
    static var isHomeAddressSet: Bool {
        let address = UserDefaults.standard.string(forKey: homeAddressKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !address.isEmpty
    }

    /// Testable origin policy: named area wins, else Home when that setting is on
    /// or there is no pin, else the current pin.
    static func originPolicy(
        for query: String,
        homeAddressIsSet: Bool,
        searchFrom: PlaceSearchFrom = .currentLocation,
        hasLocationPin: Bool = false
    ) -> PlaceSearchOriginPolicy {
        searchPlan(for: query).originPolicy(
            homeAddressIsSet: homeAddressIsSet,
            searchFrom: searchFrom,
            hasLocationPin: hasLocationPin
        )
    }

    static func searchPlan(for query: String) -> PlaceSearchPlan {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let splits = placeAreaSplits(from: trimmed)
        return PlaceSearchPlan(
            fullPhrase: trimmed,
            areaCandidates: splits,
            prefersNamedArea: namesAnArea(trimmed, splits: splits),
            isDistinctiveVenue: isDistinctiveVenue(trimmed)
        )
    }

    /// Full query, split-brand repair, then filler stripped. Distinctive names keep
    /// "community barn" — only articles / prepositions drop.
    static func lookupQueries(for query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var queries: [String] = []
        var seen = Set<String>()
        func add(_ value: String) {
            let next = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !next.isEmpty, seen.insert(folded(next)).inserted else { return }
            queries.append(next)
        }
        add(trimmed)
        add(stripFillerWords(trimmed))
        let glued = stripFillerWords(trimmed).replacingOccurrences(of: " ", with: "")
        if glued.count >= 6 { add(glued) }
        return queries
    }

    static func stripFillerWords(_ query: String) -> String {
        query
            .split { $0.isWhitespace }
            .filter { !lookupFiller.contains(folded(String($0)).trimmingCharacters(in: .punctuationCharacters)) }
            .joined(separator: " ")
    }

    static let distinctiveMatchMinimum = 150

    /// "coffee in menlo park" names an area. "starbucks menlo park" needs no
    /// split — Maps reads the town inside the query and the address match keeps it.
    static func namesAnArea(_ query: String, splits: [PlaceAreaSplit]) -> Bool {
        !splits.isEmpty
    }

    /// Used by EventExtractor when splitting a sentence, not by Maps lookup.
    /// Lookup never consults a chain list — it searches what she typed.
    static func isDistinctiveVenue(_ query: String) -> Bool {
        let words = query
            .split { $0.isWhitespace }
            .map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !articles.contains($0) }
        guard words.count >= 2 else { return false }
        return !PlaceMemory.isGenericPOI(query)
    }

    /// Only an explicit "in/near <area>" names an area. Splitting on word position
    /// invented areas out of venue names — "westwind" + "community barn" — and sent
    /// the wrong string to the map.
    static func placeAreaSplits(from query: String) -> [PlaceAreaSplit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var splits: [PlaceAreaSplit] = []
        var seen = Set<String>()
        func add(_ place: String, _ area: String) {
            let place = place.trimmingCharacters(in: .whitespacesAndNewlines)
            var area = area.trimmingCharacters(in: .whitespacesAndNewlines)
            area = area.replacingOccurrences(
                of: #"(?i)^(?:in|near|around|by|at)\s+"#,
                with: "",
                options: .regularExpression
            )
            guard !place.isEmpty, !area.isEmpty else { return }
            let key = "\(place.lowercased())|\(area.lowercased())"
            guard seen.insert(key).inserted else { return }
            splits.append(PlaceAreaSplit(place: place, area: area))
        }

        if let split = areaPrepositionSplit(from: trimmed) {
            add(split.place, split.area)
        }
        return splits
    }

    /// "mcdonalds in menlo park" -> place "mcdonalds", area "menlo park".
    static func areaPrepositionSplit(from query: String) -> PlaceAreaSplit? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let nsText = trimmed as NSString
        let full = NSRange(location: 0, length: nsText.length)
        let pattern = #"^(?i)(.+?)\s+(?:in|near|around|by|at)\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, options: [], range: full),
              match.numberOfRanges == 3
        else {
            return nil
        }
        let place = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        let area = nsText.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty, !area.isEmpty else { return nil }
        return PlaceAreaSplit(place: place, area: area)
    }

    /// Picks the nearest candidate within `maxDistance`. Far franchises are dropped.
    static func closestMapItem(
        in items: [MKMapItem],
        near center: CLLocation,
        maxDistance: CLLocationDistance = 40_000
    ) -> MKMapItem? {
        items
            .compactMap { item -> (MKMapItem, CLLocationDistance)? in
                guard let location = item.placemark.location else { return nil }
                let distance = location.distance(from: center)
                guard distance <= maxDistance else { return nil }
                return (item, distance)
            }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    static func candidate(from item: MKMapItem) -> PlaceCandidate? {
        let coordinate = item.placemark.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let address = shortAddress(item.placemark)
        guard !name.isEmpty || !address.isEmpty else { return nil }
        return PlaceCandidate(
            name: name,
            address: address,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            city: item.placemark.locality ?? "",
            isTransitOrParking: item.pointOfInterestCategory == .publicTransport
                || item.pointOfInterestCategory == .parking
        )
    }

    static func distinctiveMatchScore(query: String, name: String, address: String = "") -> Int {
        let q = significantTokens(query)
        guard !q.isEmpty else { return 0 }
        let foldedName = folded(name)
        let foldedQuery = folded(query)
        if foldedName == foldedQuery { return 1000 }
        if foldedName.contains(foldedQuery) { return 800 + q.count * 10 }
        let compactName = compactForMatch(foldedName) + compactForMatch(address)
        let typed = compactForMatch(q.joined())
        // "in n out" is In-N-Out Burger.
        if typed.count >= 4, compactForMatch(foldedName).contains(typed) { return 800 + q.count * 10 }
        let contentTokens = q.filter { $0.count >= 3 }
        // The long words have to be most of what she typed — "out" alone is
        // not "in n out", and "Lash Out Loud" is not In-N-Out.
        let covered = contentTokens.joined().count * 10 >= typed.count * 6
        // "BobaGuys" / "Sidewalk Juice Palo Alto" still match typed "boba guys".
        if covered, !contentTokens.isEmpty, contentTokens.allSatisfy(compactName.contains) {
            return 700 + contentTokens.count * 10
        }
        if covered, !contentTokens.isEmpty, compactName.contains(contentTokens.joined()) { return 650 }
        let hay = significantTokens(name) + significantTokens(address)
        let overlap = q.filter { token in
            hay.contains { candidate in
                candidate == token || candidate.hasPrefix(token) || token.hasPrefix(candidate)
            }
        }
        if overlap.count == q.count { return 600 + overlap.count * 10 }
        if overlap.count >= 2 { return 200 + overlap.count * 10 }
        if let first = q.first, first.count >= 5, overlap.contains(first) { return 150 }
        return 0
    }

    static func significantTokens(_ text: String) -> [String] {
        text.split { $0.isWhitespace }
            .map { folded(String($0)).trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !lookupFiller.contains($0) }
    }

    /// True when the string already looks like a street address or a resolved "Name · Address".
    static func isSpecificAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains(" · ") { return true }

        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)
        let range = NSRange(location: 0, length: (trimmed as NSString).length)
        if let match = detector?.firstMatch(in: trimmed, options: [], range: range),
           match.resultType.contains(.address),
           let street = match.addressComponents?[.street],
           street.rangeOfCharacter(from: .decimalDigits) != nil {
            return true
        }

        return trimmed.range(of: #"\b\d{1,6}\s+\p{L}"#, options: .regularExpression) != nil
    }

    /// Street-like span inside a longer notes line ("Meet at 27210 Altamont Rd, Los Altos Hills").
    static func addressInText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nsText = trimmed as NSString
        let full = NSRange(location: 0, length: nsText.length)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)
        if let match = detector?.firstMatch(in: trimmed, options: [], range: full),
           match.resultType.contains(.address) {
            let snippet = nsText.substring(with: match.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isSpecificAddress(snippet) { return snippet }
        }
        if let regex = try? NSRegularExpression(pattern: #"\b\d{1,6}\s+\p{L}[^,\n]{1,}(?:,\s*[^,\n]+)*"#),
           let match = regex.firstMatch(in: trimmed, options: [], range: full) {
            let snippet = nsText.substring(with: match.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isSpecificAddress(snippet) { return snippet }
        }
        if isSpecificAddress(trimmed) { return trimmed }
        return nil
    }

    private static let homePinLock = NSLock()
    private static var cachedHomePin: (address: String, location: CLLocation?)?

    private func geocodedHome() async -> CLLocation? {
        let address = UserDefaults.standard.string(forKey: Self.homeAddressKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !address.isEmpty else { return nil }
        Self.homePinLock.lock()
        if Self.cachedHomePin?.address == address {
            let cached = Self.cachedHomePin?.location
            Self.homePinLock.unlock()
            return cached
        }
        Self.homePinLock.unlock()
        // Home itself uses the US region then unbounded so a bad last-known
        // cannot recurse through geocodeMarks → geocodedHome.
        let location = try? await geocodeMarks(
            address,
            centers: []
        ).first?.location
        // Never remember a failed pin — that poisoned every later Drive pass.
        if Self.shouldRememberHomePin(location) {
            Self.homePinLock.lock()
            Self.cachedHomePin = (address, location)
            Self.homePinLock.unlock()
        }
        return location
    }

    private static let articles: Set<String> = ["a", "an", "the"]
    private static let lookupFiller: Set<String> = [
        "a", "an", "the", "at", "in", "near", "around", "by", "on", "to", "from", "and"
    ]

    private func geocodedArea(_ area: String) async -> CLLocation? {
        do {
            let marks = try await geocodeMarks(area)
            guard let mark = marks.first, Self.looksLikeNamedArea(mark, area: area) else { return nil }
            return mark.location
        } catch {
            return nil
        }
    }

    /// Last-known, then Home, then the US region, then unbounded. A previous empty
    /// or thrown result (wrong GPS region) retries instead of giving up.
    private func geocodeMarks(
        _ address: String,
        centers: [CLLocation]? = nil
    ) async throws -> [CLPlacemark] {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let hints: [CLLocation]
        if let centers {
            hints = centers
        } else {
            hints = Self.geocodeRegionCenters(
                lastKnown: locationProvider.lastKnownForSearch(),
                home: await geocodedHome()
            )
        }
        var seen = Set<String>()
        for hint in hints {
            let key = String(format: "%.4f,%.4f", hint.coordinate.latitude, hint.coordinate.longitude)
            guard seen.insert(key).inserted else { continue }
            let region = CLCircularRegion(
                center: hint.coordinate,
                radius: Self.geocodeHintRadiusMeters,
                identifier: "scedra.geocode"
            )
            do {
                let marks = try await CLGeocoder().geocodeAddressString(trimmed, in: region)
                if !marks.isEmpty { return marks }
            } catch {
                continue
            }
        }
        return try await CLGeocoder().geocodeAddressString(trimmed)
    }

    private func geocodedResolvedAddress(_ address: String, fallbackName: String) async -> ResolvedPlace? {
        do {
            let marks = try await geocodeMarks(address)
            guard let mark = marks.first, let location = mark.location else { return nil }
            let name = mark.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayName = Self.displayName(geocodedName: name, fallbackName: fallbackName)
            let line = Self.shortAddress(MKPlacemark(placemark: mark))
            return ResolvedPlace(
                name: displayName,
                address: line.isEmpty ? address : line,
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                caption: ScedraString("Address")
            )
        } catch {
            return nil
        }
    }

    /// City/neighborhood names match locality (or equal name). Rejects stray POI hits like "foods".
    static func looksLikeNamedArea(_ mark: CLPlacemark, area: String) -> Bool {
        looksLikeNamedArea(
            locality: mark.locality,
            subLocality: mark.subLocality,
            name: mark.name,
            thoroughfare: mark.thoroughfare,
            subThoroughfare: mark.subThoroughfare,
            area: area
        )
    }

    /// A geocoded venue with a street is not a town. Treating `name` as an area is
    /// what skipped "westwind community barn" after a title prefix.
    static func looksLikeNamedArea(
        locality: String?,
        subLocality: String?,
        name: String?,
        thoroughfare: String?,
        subThoroughfare: String?,
        area: String
    ) -> Bool {
        let needle = folded(area)
        guard !needle.isEmpty else { return false }
        let wordCount = area.split { $0.isWhitespace }.count
        var fields = [locality, subLocality]
            .compactMap { $0.map(folded) }
            .filter { !$0.isEmpty }
        let hasStreet = !(thoroughfare ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(subThoroughfare ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !hasStreet, let name = name.map(folded), !name.isEmpty {
            fields.append(name)
        }
        return fields.contains { field in
            if field == needle { return true }
            guard wordCount >= 2 else { return false }
            if field.contains(needle) { return true }
            // A shorter field only counts if it is itself a multi-word place name, so
            // "community barn" can't be anchored to a stray place called "Barn".
            return field.split(separator: " ").count >= 2 && needle.contains(field)
        }
    }

    /// "Westwind Community Barn · 27210 Altamont Rd" keeps the venue, not the street number.
    static func displayName(geocodedName: String, fallbackName: String) -> String {
        let geocoded = geocodedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = fallback.range(of: " · ") {
            let named = String(fallback[..<range.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !named.isEmpty { return named }
        }
        if geocoded.isEmpty { return fallback }
        if isSpecificAddress(geocoded), !isSpecificAddress(fallback), !fallback.isEmpty {
            return fallback
        }
        return geocoded
    }

    private nonisolated static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private nonisolated static func compactForMatch(_ text: String) -> String {
        folded(text).filter { $0.isLetter || $0.isNumber }
    }

    private static func displayArea(_ area: String) -> String {
        area.split { $0.isWhitespace }
            .map { $0.localizedCapitalized }
            .joined(separator: " ")
    }

    private static func shortAddress(_ placemark: MKPlacemark) -> String {
        let street = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !street.isEmpty {
            if let city = placemark.locality, !city.isEmpty {
                return "\(street), \(city)"
            }
            return street
        }
        return [placemark.locality, placemark.administrativeArea]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

}
