import Foundation
import UserNotifications

struct HomeGapNotificationDraft: Equatable {
    var identifier: String
    var title: String
    var body: String
    var fire: Date
}

/// Local reminders for a home-gap plan. Not always-on listening, not a Live Activity.
enum HomeGapNotifier {
    static let idPrefix = "scedra.homegap."

    static func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        AnalyticsManager.permissionResult(access: "notifications", granted: granted)
    }

    /// Replace every pending home-gap reminder with these suggestions.
    static func reschedule(_ suggestions: [HomeGapSuggestion], now: Date = Date()) async {
        await requestAuthorization()
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        for draft in drafts(from: suggestions, now: now) {
            let content = UNMutableNotificationContent()
            content.title = draft.title
            content.body = draft.body
            content.sound = .default
            let parts = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second],
                from: draft.fire
            )
            let request = UNNotificationRequest(
                identifier: draft.identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            try? await center.add(request)
        }
    }

    static func drafts(from suggestions: [HomeGapSuggestion], now: Date = Date()) -> [HomeGapNotificationDraft] {
        suggestions.compactMap { suggestion in
            // Stay-out / transit only. Going home is assumed; overlap cards stay on screen.
            guard suggestion.kind == .stayOut || suggestion.kind == .takeTransit else { return nil }
            guard suggestion.notifyAt > now else { return nil }
            return HomeGapNotificationDraft(
                identifier: idPrefix + suggestion.id,
                title: suggestion.headline,
                body: body(for: suggestion),
                fire: suggestion.notifyAt
            )
        }
    }

    static func body(for suggestion: HomeGapSuggestion) -> String {
        var parts = [suggestion.detail]
        if !suggestion.bringItems.isEmpty {
            parts.append(ScedraString("Bring: \(suggestion.bringItems.joined(separator: "; "))"))
        }
        return parts.joined(separator: "\n")
    }
}

/// Builds today's and tomorrow's home-gap suggestions and schedules reminders.
enum HomeGapNotificationPlanner {
    @MainActor
    static func refresh(using calendar: CalendarStore, now: Date = Date()) async {
        await refreshDrives(using: calendar, now: now)
        await refreshHomeGapOnly(using: calendar, now: now)
        await LeaveToNavigatePlanner.refresh(using: calendar, now: now)
    }

    /// Drive siblings before home-gap Maps. Home-gap used to take the
    /// 2-concurrent MKDirections gate and Apple's quota first, so a live
    /// demo showed an empty calendar.
    @MainActor
    static func refreshDrives(using calendar: CalendarStore, now: Date = Date()) async {
        let day = Calendar.current
        let tomorrow = day.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(24 * 3600)
        await CalendarTravelBackfill.refresh(
            items: calendar.events(on: now)
                + calendar.events(on: tomorrow)
                + calendar.events(on: calendar.selectedDay),
            using: calendar
        )
    }

    @MainActor
    static func refreshHomeGapOnly(using calendar: CalendarStore, now: Date = Date()) async {
        let day = Calendar.current
        let tomorrow = day.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(24 * 3600)
        let stops = (calendar.events(on: now) + calendar.events(on: tomorrow))
            .filter { !$0.isAllDay }
            .map { $0.asHomeGapStop() }
        if HomeGapLogic.consecutivePairs(from: stops).isEmpty {
            await HomeGapNotifier.reschedule([], now: now)
        } else {
            let home = await PlaceResolver().geocodedHomeLocation()
            let defaults = UserDefaults.standard
            let suggestions = await HomeGapRouter.suggestions(
                stops: stops,
                home: home,
                leavingHomeBuffer: defaults.object(forKey: UserProfile.homeGapKey) as? Int
                    ?? UserProfile.defaultHomeGapMinutes,
                walkMinutes: defaults.object(forKey: UserProfile.walkMinutesKey) as? Int ?? 15,
                preferTransit: defaults.string(forKey: UserProfile.travelModeKey) == TravelMode.transit.rawValue,
                minHomeMinutes: UserProfile.minimumHomeMinutes,
                standingBring: UserProfile.standingBringItems
            )
            await HomeGapNotifier.reschedule(suggestions, now: now)
        }
    }
}
