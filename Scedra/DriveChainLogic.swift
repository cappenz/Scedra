import Foundation

enum DriveChainKind: String, Equatable {
    /// Home → first (or next) stop.
    case fromHome
    /// Direct A → B when there is not enough time at home.
    case between
    /// Away stop → Home.
    case toHome
}

struct DriveChainStop: Equatable {
    var id: String
    var title: String
    var place: String
    var start: Date
    var end: Date
    var usesHome: Bool
    /// New Scedra “part of the event” padding already covers inbound.
    var padsInbound: Bool = false
}

struct DriveChainEstimates: Equatable {
    /// Home → stop id.
    var fromHome: [String: Int] = [:]
    /// Stop id → Home.
    var toHome: [String: Int] = [:]
    /// `"fromID|toID"` → minutes.
    var between: [String: Int] = [:]

    func betweenMinutes(from: String, to: String) -> Int? {
        between["\(from)|\(to)"]
    }

    mutating func fillMissing(from other: DriveChainEstimates) {
        for (key, minutes) in other.fromHome where fromHome[key] == nil && DriveChainLogic.isPlausibleMapsMinutes(minutes) {
            fromHome[key] = minutes
        }
        for (key, minutes) in other.toHome where toHome[key] == nil && DriveChainLogic.isPlausibleMapsMinutes(minutes) {
            toHome[key] = minutes
        }
        for (key, minutes) in other.between where between[key] == nil && DriveChainLogic.isPlausibleMapsMinutes(minutes) {
            between[key] = minutes
        }
    }
}

struct DriveChainLeg: Equatable {
    var kind: DriveChainKind
    var fromID: String?
    var toID: String?
    var fromTitle: String
    var toTitle: String
    var start: Date
    var end: Date
    var location: String
    var minutes: Int
    var existingIdentifier: String? = nil

    var chainKey: String {
        DriveChainLogic.chainKey(from: fromID, to: toID)
    }

    var driveLeg: DriveLeg {
        switch kind {
        case .fromHome: .inbound
        case .toHome: .onward
        case .between: .between
        }
    }

    var title: String {
        DriveChainLogic.title(for: self)
    }
}

struct DriveChainPlan: Equatable {
    var legs: [DriveChainLeg]
    var removeIdentifiers: [String]
}

/// A Drive to / Drive home / Drive from already on the calendar. Reconcile
/// uses this to drop junk (no place, gap-length duration) while keeping a
/// last-good Maps sibling when the live pass throttled.
struct DriveChainExistingSibling: Equatable {
    var id: String
    var chainKey: String?
    var start: Date
    var end: Date

    var minutes: Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }
}

/// One timed appointment occurrence a drive sibling can hang off.
struct DriveChainAnchor: Equatable {
    var id: String
    var start: Date
    var end: Date
}

/// Live MKDirections this pass still needs. Between first so a 2-event demo
/// gets "Drive to B from A" even when the per-pass cap is tight.
enum DriveChainMapsNeed: Equatable {
    case between(fromID: String, toID: String)
    case fromHome(stopID: String)
    case toHome(stopID: String)
}

/// First Today/Calendar appear starts Maps immediately. Later loadToday /
/// store-changed / become-active calls debounce 1.5s and must not cancel
/// the in-flight first pass.
enum DriveRefreshScheduler {
    static let laterDelayNanoseconds: UInt64 = 1_500_000_000

    static func delayNanoseconds(hasKickedOffDrives: Bool) -> UInt64 {
        hasKickedOffDrives ? laterDelayNanoseconds : 0
    }
}

/// Whole-day drive legs. Consecutive away stops share one chain so a tight
/// Boba → Target gap is one "Drive to Target from Boba" — not Drive home plus
/// a second Drive to Target from Home.
enum DriveChainLogic {
    static let homeSentinel = "home"
    /// A gap this long is "go home", not a connecting Drive to B from A.
    /// A sibling whose duration covers the whole gap is junk, not Maps minutes.
    static let largeGapMinutes = 90
    /// Maps minutes this long are not a useful calendar overlay (wrong pin / 10-hour block).
    static let maxMapsMinutes = 240

    nonisolated static func isPlausibleMapsMinutes(_ minutes: Int) -> Bool {
        minutes > 0 && minutes <= maxMapsMinutes
    }

    static func chainKey(from: String?, to: String?) -> String {
        "from:\(normalizedID(from))|to:\(normalizedID(to))"
    }

    static func isAway(_ stop: DriveChainStop) -> Bool {
        if stop.usesHome || HomeGapLogic.looksLikeHome(stop.place) { return false }
        return !stop.place.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A 10-hour afternoon is not "maybe too tight to go home". Only ask Maps
    /// for A→B when going home is known not to fit, or the gap is shorter than
    /// the sit-at-home floor (so a back-to-back hop is the only option).
    static func shouldRequestBetween(
        gap: Int,
        aToHome: Int?,
        homeToB: Int?,
        minHomeMinutes: Int,
        leavingHomeBuffer: Int
    ) -> Bool {
        if let aToHome, let homeToB, aToHome > 0, homeToB > 0 {
            return !HomeGapLogic.canGoHome(
                gap: gap,
                aToHome: aToHome,
                homeToB: homeToB,
                minHomeMinutes: minHomeMinutes,
                buffer: leavingHomeBuffer
            )
        }
        return gap < max(minHomeMinutes, 0) + max(leavingHomeBuffer, 0)
    }

    /// Stay-out A→B of Maps minutes sitting after A — never the gap length.
    /// Call only when a straddle does not apply (`gap >= aToB`).
    static func shouldWriteStayOutHop(
        gap: Int,
        aToB: Int,
        homeMinutesKnown: Bool,
        minHomeMinutes: Int,
        leavingHomeBuffer: Int
    ) -> Bool {
        guard aToB > 0, gap >= aToB else { return false }
        if homeMinutesKnown { return true }
        return gap < max(minHomeMinutes, 0) + max(leavingHomeBuffer, 0)
    }

    /// Drive to / from whose host has no real place, or a between-leg that
    /// filled a long gap with the gap itself — never a Maps duration.
    static func isJunkSibling(_ sibling: DriveChainExistingSibling, stops: [DriveChainStop]) -> Bool {
        let duration = sibling.minutes
        if duration <= 0 || duration > maxMapsMinutes { return true }
        let awayStops = stops.filter(isAway)
        let awayIDs = Set(awayStops.map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: stops.map { ($0.id, $0) })
        guard let key = sibling.chainKey, let ends = chainKeyEndpoints(key) else {
            return duration >= largeGapMinutes
        }
        if ends.from != homeSentinel, !awayIDs.contains(ends.from) { return true }
        if ends.to != homeSentinel, !awayIDs.contains(ends.to) { return true }
        if ends.from != homeSentinel, ends.to != homeSentinel,
           let first = byID[ends.from], let second = byID[ends.to] {
            let gap = Int(second.start.timeIntervalSince(first.end) / 60)
            if fillsLargeGap(duration: duration, gap: gap) { return true }
        }
        return false
    }

    /// Order live Maps work so a short demo cannot starve A→B. Home legs after
    /// that. A 10-hour gap does not enqueue A→B — that is Drive home + Drive to.
    static func mapsNeeds(
        away: [DriveChainStop],
        estimates: DriveChainEstimates,
        includeFromHome: Bool,
        includeToHome: Bool,
        minHomeMinutes: Int = 0,
        leavingHomeBuffer: Int = 0
    ) -> [DriveChainMapsNeed] {
        let ordered = away.filter(isAway).sorted { $0.start < $1.start }
        var needs: [DriveChainMapsNeed] = []
        var seen = Set<String>()
        func add(_ need: DriveChainMapsNeed) {
            let key: String
            switch need {
            case .between(let fromID, let toID): key = "between:\(fromID)|\(toID)"
            case .fromHome(let stopID): key = "fromHome:\(stopID)"
            case .toHome(let stopID): key = "toHome:\(stopID)"
            }
            guard seen.insert(key).inserted else { return }
            needs.append(need)
        }

        if ordered.count >= 2 {
            for index in 0..<(ordered.count - 1) {
                let first = ordered[index]
                let second = ordered[index + 1]
                if DriveTimeLogic.isSamePlace(first.place, second.place) { continue }
                if let minutes = estimates.betweenMinutes(from: first.id, to: second.id), minutes > 0 {
                    continue
                }
                let gap = Int(second.start.timeIntervalSince(first.end) / 60)
                guard shouldRequestBetween(
                    gap: gap,
                    aToHome: estimates.toHome[first.id],
                    homeToB: estimates.fromHome[second.id],
                    minHomeMinutes: minHomeMinutes,
                    leavingHomeBuffer: leavingHomeBuffer
                ) else { continue }
                add(.between(fromID: first.id, toID: second.id))
            }
        }

        if includeFromHome, let first = ordered.first, !first.padsInbound,
           (estimates.fromHome[first.id] ?? 0) <= 0 {
            add(.fromHome(stopID: first.id))
        }
        if includeToHome, let last = ordered.last, (estimates.toHome[last.id] ?? 0) <= 0 {
            add(.toHome(stopID: last.id))
        }

        for stop in ordered {
            if includeFromHome, !stop.padsInbound, (estimates.fromHome[stop.id] ?? 0) <= 0 {
                add(.fromHome(stopID: stop.id))
            }
            if includeToHome, (estimates.toHome[stop.id] ?? 0) <= 0 {
                add(.toHome(stopID: stop.id))
            }
        }
        return needs
    }

    static func title(for leg: DriveChainLeg, mode: TravelMode = .drive) -> String {
        switch leg.kind {
        case .fromHome:
            return DriveTimeLogic.driveEventTitle(place: leg.location, appointmentTitle: leg.toTitle, mode: mode)
        case .toHome:
            return DriveTimeLogic.onwardEventTitle(from: leg.fromTitle, goingHome: true, mode: mode)
        case .between:
            return DriveTimeLogic.betweenEventTitle(from: leg.fromTitle, to: leg.toTitle, mode: mode)
        }
    }

    /// Back-to-back straddle only: Maps minutes do not fit in the gap, so the
    /// sibling is centered on the A.end–B.start seam. A 10-hour gap is never
    /// a connecting drive — that path returns nil.
    static func connectingDriveWindow(
        firstEnd: Date,
        secondStart: Date,
        minutes: Int
    ) -> (start: Date, end: Date)? {
        guard isPlausibleMapsMinutes(minutes) else { return nil }
        let duration = TimeInterval(minutes * 60)
        let gap = secondStart.timeIntervalSince(firstEnd)
        guard gap < duration else { return nil }
        let seam = firstEnd.addingTimeInterval(gap / 2)
        let start = seam.addingTimeInterval(-duration / 2)
        let end = start.addingTimeInterval(duration)
        guard end > start else { return nil }
        return (start, end)
    }

    /// Stay-out hop: Maps minutes after A, never the free gap.
    static func hopAfter(_ firstEnd: Date, minutes: Int) -> (start: Date, end: Date)? {
        guard isPlausibleMapsMinutes(minutes) else { return nil }
        let end = firstEnd.addingTimeInterval(TimeInterval(minutes * 60))
        guard end > firstEnd else { return nil }
        return (firstEnd, end)
    }

    /// How far a sibling may sit from its appointment and still be that
    /// occurrence's drive. Recurring occurrences share one EventKit id, so the
    /// key alone cannot tell Monday's "Drive to Work" from Tuesday's.
    static let siblingReach: TimeInterval = 6 * 3600

    /// The day pass that should keep, update, or delete this sibling. A drive
    /// whose appointment starts on another day (overnight events, the next
    /// occurrence of a recurring event) belongs to that day's pass. Orphans
    /// with no nearby appointment belong to the day they sit on.
    static func siblingBelongs(
        _ sibling: DriveChainExistingSibling,
        dayStart: Date,
        dayEnd: Date,
        anchors: [DriveChainAnchor]
    ) -> Bool {
        let onDay = sibling.start >= dayStart && sibling.start < dayEnd
        guard let key = sibling.chainKey, let ends = chainKeyEndpoints(key) else { return onDay }
        let ids = Set([ends.from, ends.to]).subtracting([homeSentinel])
        let near = anchors.filter { anchor in
            ids.contains(anchor.id)
                && sibling.end > anchor.start.addingTimeInterval(-siblingReach)
                && sibling.start < anchor.end.addingTimeInterval(siblingReach)
        }
        guard !near.isEmpty else { return onDay }
        return near.contains { $0.start >= dayStart && $0.start < dayEnd }
    }

    /// A drive the user put on the calendar themselves already explains that
    /// trip. Drop overlapping legs (and the Scedra copy, if one was written).
    static func droppingLegs(
        coveredBy windows: [(start: Date, end: Date)],
        from plan: DriveChainPlan
    ) -> DriveChainPlan {
        guard !windows.isEmpty else { return plan }
        var legs: [DriveChainLeg] = []
        var remove = plan.removeIdentifiers
        for leg in plan.legs {
            let covered = windows.contains { leg.start < $0.end && leg.end > $0.start }
            if !covered {
                legs.append(leg)
            } else if let existing = leg.existingIdentifier, !remove.contains(existing) {
                remove.append(existing)
            }
        }
        return DriveChainPlan(legs: legs, removeIdentifiers: remove)
    }

    static func fillsLargeGap(duration: Int, gap: Int) -> Bool {
        gap >= largeGapMinutes && duration >= gap
    }

    static func plan(
        stops: [DriveChainStop],
        estimates: DriveChainEstimates,
        minHomeMinutes: Int,
        leavingHomeBuffer: Int = 0,
        existingIdentifiers: [String: String] = [:],
        staleIdentifiers: [String] = [],
        junkIdentifiers: [String] = [],
        homeLabel: String = ScedraString("Home"),
        mode: TravelMode = .drive
    ) -> DriveChainPlan {
        let away = stops.filter(isAway).sorted { $0.start < $1.start }
        var legs: [DriveChainLeg] = []
        let buffer = max(leavingHomeBuffer, 0)
        let homeName = {
            let trimmed = homeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? ScedraString("Home") : trimmed
        }()

        func append(_ draft: DriveChainLeg) {
            guard draft.end > draft.start, isPlausibleMapsMinutes(draft.minutes) else { return }
            // Never drop a needed drive because it overlaps an appointment.
            // Back-to-back A→B straddles the seam; first-from-Home and last
            // Drive home still explain TO and FROM even when they overlap.
            var next = draft
            next.existingIdentifier = existingIdentifiers[draft.chainKey]
            legs.append(next)
        }

        if let first = away.first, !first.padsInbound {
            if let minutes = estimates.fromHome[first.id], minutes > 0 {
                let duration = minutes + buffer
                let end = first.start
                let start = end.addingTimeInterval(TimeInterval(-duration * 60))
                append(
                    DriveChainLeg(
                        kind: .fromHome,
                        fromID: nil,
                        toID: first.id,
                        fromTitle: homeName,
                        toTitle: first.title,
                        start: start,
                        end: end,
                        location: first.place,
                        minutes: duration
                    )
                )
            }
        }

        if away.count >= 2 {
            for index in 0..<(away.count - 1) {
                let first = away[index]
                let second = away[index + 1]
                if DriveTimeLogic.isSamePlace(first.place, second.place) { continue }

                let gap = Int(second.start.timeIntervalSince(first.end) / 60)
                let aToHome = estimates.toHome[first.id]
                let homeToB = estimates.fromHome[second.id]
                let aToB = estimates.betweenMinutes(from: first.id, to: second.id)
                let goHome = HomeGapLogic.canGoHome(
                    gap: gap,
                    aToHome: aToHome,
                    homeToB: homeToB,
                    minHomeMinutes: minHomeMinutes,
                    buffer: buffer
                )
                let homeMinutesKnown = (aToHome ?? 0) > 0 && (homeToB ?? 0) > 0

                func appendHomeAfterA() {
                    guard let aToHome, aToHome > 0 else { return }
                    let start = first.end
                    let end = start.addingTimeInterval(TimeInterval(aToHome * 60))
                    append(
                        DriveChainLeg(
                            kind: .toHome,
                            fromID: first.id,
                            toID: nil,
                            fromTitle: first.title,
                            toTitle: homeName,
                            start: start,
                            end: end,
                            location: homeName,
                            minutes: aToHome
                        )
                    )
                }
                func appendDriveToBFromHome() {
                    guard let homeToB, homeToB > 0, !second.padsInbound else { return }
                    let duration = homeToB + buffer
                    let end = second.start
                    let start = end.addingTimeInterval(TimeInterval(-duration * 60))
                    append(
                        DriveChainLeg(
                            kind: .fromHome,
                            fromID: nil,
                            toID: second.id,
                            fromTitle: homeName,
                            toTitle: second.title,
                            start: start,
                            end: end,
                            location: second.place,
                            minutes: duration
                        )
                    )
                }
                func appendBetween(start: Date, end: Date, minutes: Int) {
                    guard minutes > 0, end > start, !fillsLargeGap(duration: minutes, gap: gap) else { return }
                    append(
                        DriveChainLeg(
                            kind: .between,
                            fromID: first.id,
                            toID: second.id,
                            fromTitle: first.title,
                            toTitle: second.title,
                            start: start,
                            end: end,
                            location: second.place,
                            minutes: minutes
                        )
                    )
                }

                if let aToB, aToB > 0, gap < aToB,
                   let window = connectingDriveWindow(
                    firstEnd: first.end,
                    secondStart: second.start,
                    minutes: aToB
                   ) {
                    appendBetween(start: window.start, end: window.end, minutes: aToB)
                    continue
                }

                if goHome {
                    appendHomeAfterA()
                    appendDriveToBFromHome()
                    continue
                }

                if let aToB, aToB > 0, shouldWriteStayOutHop(
                    gap: gap,
                    aToB: aToB,
                    homeMinutesKnown: homeMinutesKnown,
                    minHomeMinutes: minHomeMinutes,
                    leavingHomeBuffer: buffer
                ), let window = hopAfter(first.end, minutes: aToB) {
                    appendBetween(start: window.start, end: window.end, minutes: aToB)
                    continue
                }

                // Large gap without a complete go-home picture: write the home
                // legs we do have. Never invent a 10-hour Drive to B from A.
                appendHomeAfterA()
                appendDriveToBFromHome()
            }
        }

        if let last = away.last {
            let alreadyHome = legs.contains { $0.kind == .toHome && $0.fromID == last.id }
            if !alreadyHome, let minutes = estimates.toHome[last.id], minutes > 0 {
                let start = last.end
                let end = start.addingTimeInterval(TimeInterval(minutes * 60))
                append(
                    DriveChainLeg(
                        kind: .toHome,
                        fromID: last.id,
                        toID: nil,
                        fromTitle: last.title,
                        toTitle: homeName,
                        start: start,
                        end: end,
                        location: homeName,
                        minutes: minutes
                    )
                )
            }
        }

        let used = Set(legs.compactMap(\.existingIdentifier))
        let usedKeys = Set(legs.map(\.chainKey))
        let awayIDs = Set(away.map(\.id))
        let junk = Set(
            junkIdentifiers
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let remove = staleIdentifiers.filter { id in
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || used.contains(trimmed) { return false }
            if junk.contains(trimmed) { return true }
            if let key = existingIdentifiers.first(where: { $0.value == trimmed })?.key {
                if isPlausibleChainKey(key, awayIDs: awayIDs),
                   !usedKeys.contains(key),
                   !hasReplacementEstimate(key, estimates: estimates),
                   !pairAlreadyPlanned(key, usedKeys: usedKeys) {
                    return false
                }
            }
            return true
        }
        return DriveChainPlan(legs: legs, removeIdentifiers: remove)
    }

    /// `from:id|to:id` still belongs to today's away stops (or Home).
    static func isPlausibleChainKey(_ key: String, awayIDs: Set<String>) -> Bool {
        guard let ends = chainKeyEndpoints(key) else { return false }
        let fromOK = ends.from == homeSentinel || awayIDs.contains(ends.from)
        let toOK = ends.to == homeSentinel || awayIDs.contains(ends.to)
        return fromOK && toOK
    }

    /// True when Maps (or a seeded sibling duration) can replace this same leg.
    /// Home-via minutes must not count as a replacement for A→B: a tight or
    /// zero gap never goes home, and a throttled A→B pass must keep the last
    /// good "Drive to B from A". `pairAlreadyPlanned` drops A→B once Home
    /// legs for that pair are actually written.
    static func hasReplacementEstimate(_ key: String, estimates: DriveChainEstimates) -> Bool {
        guard let ends = chainKeyEndpoints(key) else { return false }
        if ends.from == homeSentinel {
            return (estimates.fromHome[ends.to] ?? 0) > 0
        }
        if ends.to == homeSentinel {
            return (estimates.toHome[ends.from] ?? 0) > 0
        }
        if let between = estimates.betweenMinutes(from: ends.from, to: ends.to), between > 0 {
            return true
        }
        return false
    }

    /// A successful A→B or Home leg for the same pair means this unused sibling is stale.
    static func pairAlreadyPlanned(_ key: String, usedKeys: Set<String>) -> Bool {
        guard let ends = chainKeyEndpoints(key) else { return false }
        if ends.from == homeSentinel {
            return usedKeys.contains { planned in
                planned.hasSuffix("|to:\(ends.to)") && planned != chainKey(from: nil, to: ends.to)
            }
        }
        if ends.to == homeSentinel {
            return usedKeys.contains { planned in
                planned.hasPrefix("from:\(ends.from)|") && planned != chainKey(from: ends.from, to: nil)
            }
        }
        return usedKeys.contains(chainKey(from: ends.from, to: nil))
            || usedKeys.contains(chainKey(from: nil, to: ends.to))
    }

    static func chainKeyEndpoints(_ key: String) -> (from: String, to: String)? {
        guard key.hasPrefix("from:"), let separator = key.range(of: "|to:") else { return nil }
        let from = String(key[key.index(key.startIndex, offsetBy: 5)..<separator.lowerBound])
        let to = String(key[separator.upperBound...])
        if from.isEmpty || to.isEmpty { return nil }
        return (from, to)
    }

    private static func normalizedID(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? homeSentinel : trimmed
    }
}
