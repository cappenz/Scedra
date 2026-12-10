import Foundation

/// Task place search uses the same `PlaceResolver` path as events.
/// Title vs place is split before Maps so a venue is not buried under "buy groceries".
enum TaskPlaceLookup {
    /// Location field first. Named-area queries stay whole. Empty location can still
    /// pick up a street in notes, a remembered type, or a venue sitting in the title.
    static func searchQuery(title: String, location: String, notes: String = "") -> String {
        let location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !location.isEmpty {
            return placeQuery(from: location)
        }
        if let notesAddress = PlaceResolver.addressInText(notes) {
            return notesAddress
        }
        guard !title.isEmpty else { return "" }
        return placeQuery(from: title)
    }

    static func needsRetry(_ task: ScedraTask) -> Bool {
        guard !task.isCompleted, !task.hasPinnedPlace else { return false }
        let location = task.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !location.isEmpty { return true }

        if PlaceResolver.addressInText(task.notes) != nil { return true }
        if PlaceMemory.remembered(forTitle: task.title) != nil { return true }
        if PlaceMemory.remembered(matchingPlaceQuery: task.title) != nil { return true }

        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        if PlaceMemory.isGenericPOI(title) { return true }
        let split = EventExtractor.titleAndPlace(in: title)
        let place = split.place.trimmingCharacters(in: .whitespacesAndNewlines)
        return !place.isEmpty && folded(place) != folded(title)
    }

    /// Saved places, PlaceMemory, then PlaceResolver — never a live GPS wait.
    static func resolve(
        _ task: ScedraTask,
        using resolver: PlaceResolver
    ) async -> ScedraTask {
        await resolve(
            task,
            savedPlace: { await resolver.resolvedSavedPlace(matching: $0) },
            maps: { await resolver.resolveWithoutLiveGPS($0) }
        )
    }

    static func resolve(
        _ task: ScedraTask,
        savedPlace: ((String) async -> ResolvedPlace?)? = nil,
        maps: (String) async -> ResolvedPlace?
    ) async -> ScedraTask {
        var next = task
        let query = searchQuery(title: next.title, location: next.location, notes: next.notes)
        let title = next.title.trimmingCharacters(in: .whitespacesAndNewlines)

        if next.hasPinnedPlace, PlaceResolver.isSpecificAddress(next.location) {
            return next
        }

        if let savedPlace {
            var savedQueries = [query, title]
            if !query.isEmpty, !title.isEmpty { savedQueries.append("\(title) \(query)") }
            for candidate in savedQueries where !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let saved = await savedPlace(candidate), saved.hasUsablePin {
                    apply(saved, to: &next)
                    return next
                }
            }
        }

        if PlaceMemory.shouldPreferMemory(title: title, locationQuery: query),
           let remembered = PlaceMemory.remembered(forTitle: title),
           remembered.latitude != nil, remembered.longitude != nil {
            next.applyRememberedPlace(remembered)
            remember(next)
            return next
        }

        guard !query.isEmpty else { return next }
        if let place = await maps(query), place.hasUsablePin {
            apply(place, to: &next)
        }
        return next
    }

    static func apply(_ place: ResolvedPlace, to task: inout ScedraTask) {
        task.applyResolvedPlace(place)
        remember(task)
    }

    private static func remember(_ task: ScedraTask) {
        PlaceMemory.remember(
            title: task.title,
            location: task.location,
            latitude: task.locationLatitude,
            longitude: task.locationLongitude
        )
    }

    /// Drop leading title words first. Named area still wins on the venue that remains
    /// ("mcdonalds menlo park"), instead of treating "at" in a task sentence as a town.
    private static func placeQuery(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if PlaceResolver.isSpecificAddress(trimmed) {
            return trimmed
        }
        let split = EventExtractor.titleAndPlace(in: trimmed)
        let place = split.place.trimmingCharacters(in: .whitespacesAndNewlines)
        return place.isEmpty ? trimmed : place
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
