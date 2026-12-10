import CoreLocation
import Foundation
import MapKit

/// Backfills drive/transit minutes onto timed EventKit events that already have a place.
/// Uses `TravelEstimator` / `PlaceResolver` — never a second Maps stack.
/// Apple Calendar events keep their EventKit start/end and get linked travel blocks
/// above and below. Settings “part of the event” never pads existing events.
enum CalendarTravelBackfill {
    /// Tests replace Maps with known minutes. Production leaves this nil.
    static var estimateProvider: (([DriveChainStop]) async -> DriveChainEstimates)?
    /// Live `MKDirections` this pass. Cache hits are free; the 2-at-a-time gate
    /// still applies. Sized so a Home + two-away demo (between + inbound +
    /// home + remaining home legs) finishes in one pass.
    static let liveDirectionsPerPass = 16

    static func shouldEstimate(_ item: TodayItem) -> Bool {
        guard !item.isAllDay, !item.isDriveEvent else { return false }
        if item.savedInfo.driveLine != nil { return false }
        return destinationQuery(for: item) != nil || item.navigationCoordinate != nil
    }

    /// Missing pin or missing drive sibling — retry even when notes already exist.
    static func needsTravelRetry(_ item: TodayItem, hasDriveSibling: Bool = false) -> Bool {
        guard !item.isAllDay, !item.isDriveEvent else { return false }
        guard destinationQuery(for: item) != nil || item.navigationCoordinate != nil else {
            return false
        }
        if item.navigationCoordinate == nil { return true }
        return !hasDriveSibling
    }

    /// Location text, street after ·, or an address in notes. Never the title —
    /// that turned "Class" / "Lunch" into fake Drive to blocks hours long.
    static func destinationQuery(for item: TodayItem) -> String? {
        let location = item.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let notesAddress = addressFromNotes(item)
        if !location.isEmpty {
            if PlaceResolver.isSpecificAddress(location) { return location }
            if let notesAddress, PlaceResolver.isSpecificAddress(notesAddress) {
                return "\(location) · \(notesAddress)"
            }
            return location
        }
        if let notesAddress, !notesAddress.isEmpty { return notesAddress }
        let fromNotes = item.savedInfo.placeFromNotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !fromNotes.isEmpty { return fromNotes }
        return nil
    }

    static func addressFromNotes(_ item: TodayItem) -> String? {
        var lines: [String] = []
        if let place = item.savedInfo.placeFromNotes { lines.append(place) }
        lines.append(contentsOf: item.savedInfo.extraLines)
        if let notes = item.notes {
            lines.append(contentsOf: notes.components(separatedBy: .newlines))
        }
        var seen = Set<String>()
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            if SavedAppointmentInfo.isManagedDetailLine(trimmed) { continue }
            if trimmed == EventNotes.marker { continue }
            if PlaceResolver.isSpecificAddress(trimmed) { return trimmed }
            if let snippet = PlaceResolver.addressInText(trimmed) { return snippet }
        }
        return nil
    }

    /// Appointments that already have a Drive to / Drive home / between sibling.
    static func siblingAppointmentIDs(from drives: [TodayItem]) -> Set<String> {
        var ids = Set<String>()
        for drive in drives {
            let ends = DriveTimeLogic.endpointIDs(fromNotes: drive.notes)
            if let from = ends.from { ids.insert(from) }
            if let to = ends.to { ids.insert(to) }
            if let linked = DriveTimeLogic.appointmentIdentifier(fromDriveNotes: drive.notes) {
                ids.insert(linked)
            }
        }
        return ids
    }

    /// Missing siblings first so a throttled pass still plants the first Drive to.
    static func prioritizedForRetry(
        _ items: [TodayItem],
        siblingIDs: Set<String>
    ) -> [TodayItem] {
        items.sorted { lhs, rhs in
            let leftMissing = !siblingIDs.contains(lhs.id)
            let rightMissing = !siblingIDs.contains(rhs.id)
            if leftMissing != rightMissing { return leftMissing && !rightMissing }
            return lhs.officialStart < rhs.officialStart
        }
    }

    /// Never skip because the event was created in Apple Calendar.
    static func skipsMissingScedraIdentifier(_ item: TodayItem) -> Bool {
        _ = item.savedInfo.isScedraEvent
        return false
    }

    @MainActor
    static func fill(
        _ item: TodayItem,
        origin: CLLocation,
        fromHome: Bool,
        mode: TravelMode,
        bufferMinutes: Int,
        neighbors: DriveNeighborContext = DriveNeighborContext(),
        resolve: (String) async -> ResolvedPlace?,
        estimate: (CLLocation, Double, Double, TravelMode, Date, Date, Int, Bool) async -> TravelEstimate?,
        write: (TodayItem, TravelEstimate, Double?, Double?, DriveNeighborContext) async throws -> Void
    ) async {
        guard shouldEstimate(item), !skipsMissingScedraIdentifier(item) else { return }

        var latitude = item.latitude
        var longitude = item.longitude
        if latitude == nil || longitude == nil {
            guard let query = destinationQuery(for: item),
                  let place = await resolve(query),
                  let lat = place.latitude,
                  let lng = place.longitude
            else { return }
            latitude = lat
            longitude = lng
        }
        guard let latitude, let longitude else { return }

        guard let travel = await estimate(
            origin,
            latitude,
            longitude,
            mode,
            item.officialStart,
            item.officialEnd,
            bufferMinutes,
            fromHome
        ) else { return }

        var context = neighbors
        if context.onwardGoesHome,
           (context.onwardPlace ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            context.onwardPlace = ScedraString("Home")
        }
        if context.onwardMinutes == nil || (context.onwardMinutes ?? 0) <= 0 {
            let minutes = DriveTimeLogic.reasonableReturnMinutes(travel: travel, neighbors: context)
            context.onwardMinutes = minutes > 0 ? minutes : nil
        }

        try? await write(item, travel, latitude, longitude, context)
    }

    @MainActor
    static func refresh(
        items: [TodayItem],
        using calendar: CalendarStore,
        resolver: PlaceResolver = PlaceResolver()
    ) async {
        let unique = timedAppointments(items)
        guard unique.contains(where: { !$0.isDriveEvent && !$0.isAllDay }) else { return }
        var days = Set<Date>()
        let calendarDay = Calendar.current
        for item in unique {
            days.insert(calendarDay.startOfDay(for: item.officialStart))
            days.insert(calendarDay.startOfDay(for: item.start))
        }
        // Siblings first. Notes fill used to burn MKDirections before the chain
        // ever ran — GEOError -3 then left the demo calendar empty.
        for day in days.sorted() {
            await calendar.reconcileDrives(on: day)
        }
        let pin = await resolver.resolvedSearchOrigin()
        let defaults = UserDefaults.standard
        let mode = TravelMode.appointmentDefault()
        let buffer = defaults.object(forKey: UserProfile.homeGapKey) as? Int
            ?? UserProfile.defaultHomeGapMinutes
        if let pin {
            for (index, item) in unique.enumerated() where shouldEstimate(item) {
                let previous = unique[..<index].last { !$0.isDriveEvent }
                await fill(
                    item,
                    origin: pin.location,
                    fromHome: pin.fromHome,
                    mode: item.savedInfo.travelMode ?? mode,
                    bufferMinutes: buffer,
                    neighbors: DriveNeighborContext(previousPlace: previous?.placeLabel),
                    resolve: { await resolver.resolve($0, allowLiveGPS: false) },
                    estimate: { origin, latitude, longitude, mode, start, end, buffer, fromHome in
                        await TravelEstimator.roundTripEstimate(
                            from: origin,
                            toLatitude: latitude,
                            longitude: longitude,
                            mode: mode,
                            start: start,
                            end: end,
                            bufferMinutes: buffer,
                            fromHome: fromHome
                        )
                    },
                    write: { item, travel, latitude, longitude, neighbors in
                        try calendar.updateTravelNotes(
                            for: item,
                            travel: travel,
                            latitude: latitude,
                            longitude: longitude,
                            neighbors: neighbors
                        )
                    }
                )
            }
        }
    }

    /// Rebuild the day's Drive to / Drive from / Drive home siblings as one chain.
    @MainActor
    static func reconcileDriveChain(
        items: [TodayItem],
        using calendar: CalendarStore,
        resolver: PlaceResolver = PlaceResolver(),
        origin: CLLocation? = nil,
        homeLocation: CLLocation? = nil,
        homeLabel: String? = nil,
        seeded: DriveChainEstimates = DriveChainEstimates(),
        day requestedDay: Date? = nil,
        freshMaps: Bool = false,
        allowLiveMaps: Bool = true,
        quickPass: Bool = false
    ) async -> Bool {
        let clock = Calendar.current
        let unique: [TodayItem]
        let day: Date?
        let userDrives: [TodayItem]
        let drives: [TodayItem]
        if let requestedDay {
            // Items span yesterday…tomorrow so ownership can see neighbours;
            // this pass only plans appointments that start on its own day.
            let dayStart = clock.startOfDay(for: requestedDay)
            let dayEnd = clock.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let allTimed = timedOccurrences(items)
            unique = timedAppointments(allTimed.filter { $0.officialStart >= dayStart && $0.officialStart < dayEnd })
            day = dayStart
            let anchors = allTimed.map {
                DriveChainAnchor(id: $0.id, start: $0.officialStart, end: $0.officialEnd)
            }
            var nearby: [TodayItem] = []
            var seen = Set<String>()
            for offset in -1...1 {
                guard let other = clock.date(byAdding: .day, value: offset, to: dayStart) else { continue }
                for sibling in calendar.driveSiblings(on: other) where seen.insert(sibling.id).inserted {
                    nearby.append(sibling)
                }
            }
            userDrives = nearby.filter {
                DriveTimeLogic.isUserMadeDrive(title: $0.title, notes: $0.notes, identifier: $0.id)
            }
            let userIDs = Set(userDrives.map(\.id))
            drives = nearby.filter { drive in
                guard !userIDs.contains(drive.id) else { return false }
                return DriveChainLogic.siblingBelongs(
                    DriveChainExistingSibling(
                        id: drive.id,
                        chainKey: DriveTimeLogic.chainKey(fromNotes: drive.notes),
                        start: drive.start,
                        end: drive.end
                    ),
                    dayStart: dayStart,
                    dayEnd: dayEnd,
                    anchors: anchors
                )
            }
        } else {
            unique = timedAppointments(items)
            day = unique.first?.officialStart
                ?? unique.first?.start
                ?? items.first { !$0.isDriveEvent }?.officialStart
                ?? items.first?.start
            userDrives = []
            if let day {
                drives = calendar.driveSiblings(on: day)
            } else {
                drives = unique.filter {
                    $0.isDriveEvent
                        || DriveTimeLogic.isScedraLinkedDrive(title: $0.title, notes: $0.notes, identifier: $0.id)
                }
            }
        }
        let ownedDriveIDs = Set(drives.map(\.id))
        // Every timed appointment that day — Scedra and Apple Calendar — including
        // ones that already have notes or failed a previous pin/drive pass.
        let appointments = unique.filter {
            !$0.isDriveEvent
                && !DriveTimeLogic.isScedraLinkedDrive(title: $0.title, notes: $0.notes, identifier: $0.id)
        }
        guard !appointments.isEmpty else {
            if !drives.isEmpty {
                let empty = DriveChainPlan(
                    legs: [],
                    removeIdentifiers: drives.map(\.id)
                )
                do {
                    try calendar.applyDriveChain(empty, calendar: nil, covering: day, owned: ownedDriveIDs)
                } catch {
                    return false
                }
            }
            return true
        }

        let defaults = UserDefaults.standard
        let buffer = defaults.object(forKey: UserProfile.homeGapKey) as? Int
            ?? UserProfile.defaultHomeGapMinutes
        let minHome = UserProfile.minimumHomeMinutes
        let mode = TravelMode.appointmentDefault()
        let transport = TravelEstimator.transportType(for: mode)
        let label = (homeLabel ?? defaults.string(forKey: PlaceResolver.homeAddressKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let usesLiveMaps = estimateProvider == nil && !quickPass
        let homePin: CLLocation?
        if !usesLiveMaps {
            homePin = homeLocation
        } else if let homeLocation {
            homePin = homeLocation
        } else if PlaceResolver.isHomeAddressSet {
            homePin = await resolver.geocodedHomeLocation()
        } else {
            homePin = nil
        }
        let travelOrigin: CLLocation?
        if !usesLiveMaps {
            travelOrigin = origin
        } else if let origin {
            travelOrigin = origin
        } else {
            travelOrigin = await resolver.resolvedSearchOrigin()?.location
        }

        let siblingIDs = siblingAppointmentIDs(from: drives)
        var resolved: [TodayItem] = []
        for item in prioritizedForRetry(appointments, siblingIDs: siblingIDs) {
            var next = item
            if usesLiveMaps,
               next.navigationCoordinate == nil,
               next.hasRealPlace,
               let query = destinationQuery(for: next),
               let place = await resolver.resolve(query, allowLiveGPS: false) {
                next.latitude = place.latitude
                next.longitude = place.longitude
                if let latitude = place.latitude, let longitude = place.longitude {
                    calendar.attachResolvedPin(
                        to: item,
                        latitude: latitude,
                        longitude: longitude
                    )
                }
            }
            resolved.append(next)
        }
        resolved.sort { $0.officialStart < $1.officialStart }

        let chainStops = resolved.map { item -> DriveChainStop in
            let place = item.hasRealPlace ? (item.placeLabel ?? "") : ""
            return DriveChainStop(
                id: item.id,
                title: item.title,
                place: place,
                start: item.officialStart,
                end: item.officialEnd,
                usesHome: !item.hasRealPlace || HomeGapLogic.looksLikeHome(place),
                padsInbound: padsInbound(for: item)
            )
        }

        var estimates = DriveChainEstimates()
        let away = chainStops.filter(DriveChainLogic.isAway)
        if let provider = estimateProvider {
            estimates = await provider(chainStops)
            estimates.fillMissing(from: seeded)
        } else if !freshMaps {
            estimates = seeded
            for item in appointments {
                if let minutes = LeaveToNavigateNotifier.driveMinutes(from: item.savedInfo.driveLine),
                   DriveChainLogic.isPlausibleMapsMinutes(minutes),
                   estimates.fromHome[item.id] == nil {
                    estimates.fromHome[item.id] = minutes
                }
                if let back = LeaveToNavigateNotifier.returnMinutes(from: item.savedInfo.driveLine),
                   DriveChainLogic.isPlausibleMapsMinutes(back),
                   estimates.toHome[item.id] == nil {
                    estimates.toHome[item.id] = back
                }
            }
        }
        if estimateProvider == nil {
            // Keep last-good sibling minutes even when this pass does not call Maps.
            if !freshMaps {
                seedEstimates(from: drives, bufferMinutes: buffer, into: &estimates)
            }
        }
        if estimateProvider == nil && allowLiveMaps && !quickPass {
            // A fresh pass asks Maps again; a sibling Maps can't replace this
            // time still stays (plan keeps last-good legs without an estimate).
            var liveBudget = liveDirectionsPerPass
            let byID = Dictionary(uniqueKeysWithValues: resolved.map { ($0.id, $0) })
            let includeFromHome = homePin != nil || travelOrigin != nil
            let includeToHome = homePin != nil
            for need in DriveChainLogic.mapsNeeds(
                away: away,
                estimates: estimates,
                includeFromHome: includeFromHome,
                includeToHome: includeToHome,
                minHomeMinutes: minHome,
                leavingHomeBuffer: buffer
            ) {
                switch need {
                case .between(let fromID, let toID):
                    guard let first = away.first(where: { $0.id == fromID }),
                          let from = byID[fromID]?.navigationCoordinate,
                          let to = byID[toID]?.navigationCoordinate,
                          !TravelEstimator.isApproximatelySamePlace(from, to)
                    else { continue }
                    let minutes = await mapsMinutesIfBudgeted(
                        from: from,
                        to: to,
                        departingAt: first.end,
                        transportType: transport,
                        budget: &liveBudget
                    )
                    if let minutes, DriveChainLogic.isPlausibleMapsMinutes(minutes) {
                        estimates.between["\(fromID)|\(toID)"] = minutes
                    }
                case .fromHome(let stopID):
                    guard let stop = away.first(where: { $0.id == stopID }),
                          let pin = byID[stopID]?.navigationCoordinate,
                          let origin = homePin ?? travelOrigin,
                          !TravelEstimator.isApproximatelySamePlace(origin.coordinate, pin)
                    else { continue }
                    let inbound = await mapsMinutesIfBudgeted(
                        from: origin.coordinate,
                        to: pin,
                        departingAt: TravelEstimator.leaveBy(
                            start: stop.start,
                            travelMinutes: 0,
                            bufferMinutes: buffer
                        ),
                        transportType: transport,
                        budget: &liveBudget
                    )
                    if let inbound, DriveChainLogic.isPlausibleMapsMinutes(inbound) {
                        estimates.fromHome[stopID] = inbound
                    }
                case .toHome(let stopID):
                    guard let stop = away.first(where: { $0.id == stopID }),
                          let pin = byID[stopID]?.navigationCoordinate,
                          let homePin,
                          !TravelEstimator.isApproximatelySamePlace(pin, homePin.coordinate)
                    else { continue }
                    let outbound = await mapsMinutesIfBudgeted(
                        from: pin,
                        to: homePin.coordinate,
                        departingAt: stop.end,
                        transportType: transport,
                        budget: &liveBudget
                    )
                    if let outbound, DriveChainLogic.isPlausibleMapsMinutes(outbound) {
                        estimates.toHome[stopID] = outbound
                    }
                }
            }
        }

        // A link-store entry for a recurring event's key can point at another
        // day's drive; reusing it would drag that drive onto this day.
        var existing = DriveEventLinkStore.allChainEntries().filter { ownedDriveIDs.contains($0.value) }
        for item in drives {
            if let key = DriveTimeLogic.chainKey(fromNotes: item.notes) {
                existing[key] = item.id
            }
        }
        let stale = Set(drives.map(\.id))
        let junk = drives.compactMap { drive -> String? in
            let sibling = DriveChainExistingSibling(
                id: drive.id,
                chainKey: DriveTimeLogic.chainKey(fromNotes: drive.notes),
                start: drive.start,
                end: drive.end
            )
            return DriveChainLogic.isJunkSibling(sibling, stops: chainStops) ? drive.id : nil
        }

        let planned = DriveChainLogic.plan(
            stops: chainStops,
            estimates: estimates,
            minHomeMinutes: minHome,
            leavingHomeBuffer: buffer,
            existingIdentifiers: existing,
            staleIdentifiers: Array(stale),
            junkIdentifiers: junk,
            homeLabel: label.isEmpty ? ScedraString("Home") : label,
            mode: mode
        )
        let plan = DriveChainLogic.droppingLegs(
            coveredBy: userDrives.map { (start: $0.start, end: $0.end) },
            from: planned
        )
        do {
            try calendar.applyDriveChain(plan, calendar: nil, covering: day, owned: ownedDriveIDs)
            return true
        } catch {
            return false
        }
    }

    /// Settings “part of the event” inbound pad is only for new Scedra Confirm
    /// saves. Existing Apple Calendar events always get a Drive to sibling.
    static func padsInbound(for item: TodayItem) -> Bool {
        guard item.savedInfo.isScedraEvent else { return false }
        guard DriveTimePlacement.resolved() == .partOfEvent else { return false }
        return item.start < item.officialStart.addingTimeInterval(-30)
    }

    /// Last written sibling duration is a known estimate — skip Maps for that pair.
    static func seedEstimates(
        from drives: [TodayItem],
        bufferMinutes: Int,
        into estimates: inout DriveChainEstimates
    ) {
        let buffer = max(bufferMinutes, 0)
        for drive in drives {
            let duration = Int(drive.end.timeIntervalSince(drive.start) / 60)
            guard DriveChainLogic.isPlausibleMapsMinutes(duration) else { continue }
            let ends = DriveTimeLogic.endpointIDs(fromNotes: drive.notes)
            switch DriveTimeLogic.inferredLeg(title: drive.title, notes: drive.notes) {
            case .inbound:
                if let to = ends.to, estimates.fromHome[to] == nil {
                    estimates.fromHome[to] = max(1, duration - buffer)
                }
            case .onward:
                if let from = ends.from, estimates.toHome[from] == nil {
                    estimates.toHome[from] = duration
                }
            case .between:
                if let from = ends.from, let to = ends.to {
                    let key = "\(from)|\(to)"
                    if estimates.between[key] == nil {
                        estimates.between[key] = duration
                    }
                }
            }
        }
    }

    /// Timed appointments only. Notes, a previous failed pin, or a Scedra vs
    /// Apple Calendar source are not reasons to drop the event.
    static func timedAppointments(_ items: [TodayItem]) -> [TodayItem] {
        var seen = Set<String>()
        return items.filter { item in
            guard !item.isAllDay else { return false }
            if item.isDriveEvent
                || DriveTimeLogic.isScedraLinkedDrive(title: item.title, notes: item.notes, identifier: item.id) {
                return false
            }
            return seen.insert(item.id).inserted
        }
        .sorted { $0.officialStart < $1.officialStart }
    }

    /// Like `timedAppointments`, but each recurring occurrence stays separate
    /// (they share one EventKit id).
    static func timedOccurrences(_ items: [TodayItem]) -> [TodayItem] {
        var seen = Set<String>()
        return items.filter { item in
            guard !item.isAllDay else { return false }
            if item.isDriveEvent
                || DriveTimeLogic.isScedraLinkedDrive(title: item.title, notes: item.notes, identifier: item.id) {
                return false
            }
            return seen.insert(item.occurrenceKey).inserted
        }
        .sorted { $0.officialStart < $1.officialStart }
    }

    /// Cache first (free). A live miss spends one of this pass's slots so a day
    /// cannot enqueue 50 Directions behind the 2-at-a-time gate.
    static func mapsMinutesIfBudgeted(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        departingAt departure: Date,
        transportType: MKDirectionsTransportType,
        budget: inout Int
    ) async -> Int? {
        if let cached = TravelEstimator.cachedMinutes(
            from: origin,
            to: destination,
            departingAt: departure,
            transportType: transportType
        ) {
            return cached
        }
        guard budget > 0 else { return nil }
        budget -= 1
        return await TravelEstimator.mapsMinutes(
            from: origin,
            to: destination,
            departingAt: departure,
            transportType: transportType
        )
    }

    private static func coordinate(latitude: Double?, longitude: Double?) -> CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        let pin = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(pin) ? pin : nil
    }
}
