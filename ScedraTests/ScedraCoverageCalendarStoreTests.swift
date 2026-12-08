import CoreLocation
import EventKit
import XCTest
@testable import Scedra

/// Batch C: EventKit integration against the isolated simulator's empty local calendar.
@MainActor
final class ScedraCoverageCalendarStoreTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private var store: CalendarStore!
    private var kit: EKEventStore!
    private var day: Date!
    private var savedPlacement: String?
    private var savedHome: String?

    override func setUp() async throws {
        try await super.setUp()
        savedPlacement = UserDefaults.standard.string(forKey: UserProfile.driveTimePlacementKey)
        savedHome = UserDefaults.standard.string(forKey: PlaceResolver.homeAddressKey)
        UserDefaults.standard.set(DriveTimePlacement.separateEvent.rawValue, forKey: UserProfile.driveTimePlacementKey)
        UserDefaults.standard.set(
            "Apple Park, One Apple Park Way, Cupertino, CA 95014",
            forKey: PlaceResolver.homeAddressKey
        )
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.key)
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.onwardKey)
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.chainMapKey)

        day = calendar.date(byAdding: .day, value: 22, to: calendar.startOfDay(for: Date()))
        store = CalendarStore()
        await store.requestAccessAndLoad()
        try XCTSkipIf(store.access != .full, "Full calendar access required for EventKit coverage tests")
        kit = EKEventStore()
        await clearTestDay()
        CalendarTravelBackfill.estimateProvider = { stops in
            var estimates = DriveChainEstimates()
            for stop in stops {
                estimates.fromHome[stop.id] = 18
                estimates.toHome[stop.id] = 18
            }
            return estimates
        }
    }

    override func tearDown() async throws {
        CalendarTravelBackfill.estimateProvider = nil
        await clearTestDay()
        if let savedPlacement {
            UserDefaults.standard.set(savedPlacement, forKey: UserProfile.driveTimePlacementKey)
        } else {
            UserDefaults.standard.removeObject(forKey: UserProfile.driveTimePlacementKey)
        }
        if let savedHome {
            UserDefaults.standard.set(savedHome, forKey: PlaceResolver.homeAddressKey)
        } else {
            UserDefaults.standard.removeObject(forKey: PlaceResolver.homeAddressKey)
        }
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.key)
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.onwardKey)
        UserDefaults.standard.removeObject(forKey: DriveEventLinkStore.chainMapKey)
        store = nil
        kit = nil
        try await super.tearDown()
    }

    func testSaveUpdateTravelNotesConflictsAndDelete() async throws {
        let start = time(15)
        let end = time(16)
        try await store.save(
            draft(title: "Coverage Clinic", start: start, minutes: 60, place: "Clinic"),
            travel: TravelEstimator.estimate(
                minutes: 18,
                mode: .drive,
                start: start,
                bufferMinutes: 0,
                returnMinutes: 18
            )
        )

        let events = timedEvents()
        let appointment = try XCTUnwrap(events.first { $0.title == "Coverage Clinic" })
        XCTAssertEqual(appointment.startDate.timeIntervalSince(start), 0, accuracy: 1)
        XCTAssertEqual(appointment.endDate.timeIntervalSince(end), 0, accuracy: 1)
        XCTAssertTrue(store.hasScedraCreatedEvent())
        XCTAssertEqual(store.eventExists(appointment.eventIdentifier), true)
        XCTAssertEqual(store.eventExists("missing-event-id"), false)

        let conflicts = store.conflicts(
            overlapping: start.addingTimeInterval(600),
            end: end.addingTimeInterval(-600)
        )
        XCTAssertTrue(conflicts.contains(where: { $0.title == "Coverage Clinic" }))

        let item = TodayItem(
            id: appointment.eventIdentifier,
            title: "Coverage Clinic",
            start: start,
            end: end,
            isAllDay: false,
            location: "Clinic",
            notes: appointment.notes,
            latitude: 37.332,
            longitude: -122.005
        )
        let updatedTravel = TravelEstimator.estimate(
            minutes: 22,
            mode: .drive,
            start: start,
            bufferMinutes: 0,
            returnMinutes: 20
        )
        try store.updateTravelNotes(
            for: item,
            travel: updatedTravel,
            latitude: 37.333,
            longitude: -122.006
        )
        kit.refreshSourcesIfNecessary()
        let refreshed = try XCTUnwrap(
            timedEvents().first { $0.eventIdentifier == appointment.eventIdentifier }
        )
        XCTAssertTrue((refreshed.notes ?? "").contains("22") || (refreshed.notes ?? "").contains("Drive"))

        store.attachResolvedPin(to: item, latitude: 37.334, longitude: -122.007)
        try store.delete(item)
        XCTAssertFalse(timedEvents().contains(where: { $0.title == "Coverage Clinic" }))
        XCTAssertEqual(store.eventExists(appointment.eventIdentifier), false)
    }

    func testTaskEventUpsertAndDeleteThroughCalendarWriter() async throws {
        let start = time(11)
        let end = time(11, 40)
        let id = try await store.upsertTaskEvent(
            existingIdentifier: nil,
            title: "Coverage Task",
            start: start,
            end: end,
            location: "Library",
            notes: "ScedraCoverageIT task"
        )
        XCTAssertFalse(id.isEmpty)
        XCTAssertEqual(store.eventExists(id), true)
        let updated = try await store.upsertTaskEvent(
            existingIdentifier: id,
            title: "Coverage Task Done",
            start: start,
            end: end,
            location: "Library",
            notes: "ScedraCoverageIT task"
        )
        XCTAssertEqual(updated, id)
        let event = try XCTUnwrap(timedEvents().first { $0.eventIdentifier == id })
        XCTAssertEqual(event.title, "Coverage Task Done")

        try await store.deleteTaskEvent(identifier: id)
        XCTAssertEqual(store.eventExists(id), false)
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func draft(title: String, start: Date, minutes: Int, place: String) -> DraftEvent {
        DraftEvent(
            title: title,
            start: start,
            durationMinutes: minutes,
            durationAssumed: false,
            location: place,
            resolvedLocation: place,
            locationLatitude: 37.332,
            locationLongitude: -122.005,
            sourceText: "ScedraCoverageIT \(title)",
            hasDate: true,
            hasTime: true
        )
    }

    private func timedEvents() -> [EKEvent] {
        kit.refreshSourcesIfNecessary()
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let predicate = kit.predicateForEvents(withStart: start, end: end, calendars: nil)
        return kit.events(matching: predicate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
    }

    private func clearTestDay() async {
        for event in timedEvents() {
            let notes = event.notes ?? ""
            let title = event.title ?? ""
            let ours = notes.contains("ScedraCoverageIT")
                || notes.contains(DriveTimeLogic.driveMarker)
                || title.hasPrefix("Coverage")
                || title.hasPrefix("Drive to")
                || title.hasPrefix("Drive home")
            if ours, event.calendar?.allowsContentModifications ?? false {
                try? kit.remove(event, span: .thisEvent, commit: true)
            }
        }
        if let store {
            store.selectedDay = day
            for item in store.driveSiblings(on: day) + store.events(on: day) {
                let title = item.title
                if title.hasPrefix("Coverage")
                    || title.hasPrefix("Drive")
                    || (item.notes ?? "").contains("ScedraCoverageIT") {
                    try? store.delete(item)
                }
            }
        }
    }
}
