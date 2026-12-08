import CoreLocation
import XCTest
@testable import Scedra

/// Batch B: CalendarTravelBackfill pure helpers (no live Maps).
final class ScedraCoverageBackfillTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private var day: Date!

    override func setUp() {
        super.setUp()
        day = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10))!
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    func testSeedEstimatesCopiesSiblingDurationsByLeg() {
        let inboundNotes = DriveTimeLogic.driveNotes(
            chainKey: DriveChainLogic.chainKey(from: nil, to: "ek-dentist"),
            fromID: nil,
            toID: "ek-dentist",
            linkedAppointmentID: "ek-dentist",
            leg: .inbound
        )
        let betweenNotes = DriveTimeLogic.driveNotes(
            chainKey: DriveChainLogic.chainKey(from: "ek-dentist", to: "ek-barn"),
            fromID: "ek-dentist",
            toID: "ek-barn",
            linkedAppointmentID: "ek-barn",
            leg: .between
        )
        let homeNotes = DriveTimeLogic.driveNotes(
            chainKey: DriveChainLogic.chainKey(from: "ek-barn", to: nil),
            fromID: "ek-barn",
            toID: nil,
            linkedAppointmentID: "ek-barn",
            leg: .onward
        )
        let drives = [
            TodayItem(
                id: "d1",
                title: ScedraString("Drive to Dentist"),
                start: time(13, 40),
                end: time(14, 0),
                isAllDay: false,
                location: "Clinic",
                notes: inboundNotes
            ),
            TodayItem(
                id: "d2",
                title: ScedraString("Drive to Barn from Dentist"),
                start: time(15, 0),
                end: time(15, 18),
                isAllDay: false,
                location: "Barn",
                notes: betweenNotes
            ),
            TodayItem(
                id: "d3",
                title: ScedraString("Drive home"),
                start: time(16, 0),
                end: time(16, 22),
                isAllDay: false,
                location: "Home",
                notes: homeNotes
            )
        ]
        var estimates = DriveChainEstimates()
        CalendarTravelBackfill.seedEstimates(from: drives, bufferMinutes: 5, into: &estimates)
        XCTAssertEqual(estimates.fromHome["ek-dentist"], 15, "inbound duration 20 minus buffer 5")
        XCTAssertEqual(estimates.between["ek-dentist|ek-barn"], 18)
        XCTAssertEqual(estimates.toHome["ek-barn"], 22)
    }

    func testSiblingAppointmentIDsAndRetryPriority() {
        let notes = DriveTimeLogic.driveNotes(
            chainKey: DriveChainLogic.chainKey(from: "ek-a", to: "ek-b"),
            fromID: "ek-a",
            toID: "ek-b",
            linkedAppointmentID: "ek-b",
            leg: .between
        )
        let drive = TodayItem(
            id: "drive-1",
            title: ScedraString("Drive to B from A"),
            start: time(14),
            end: time(14, 15),
            isAllDay: false,
            location: "B",
            notes: notes
        )
        let ids = CalendarTravelBackfill.siblingAppointmentIDs(from: [drive])
        XCTAssertTrue(ids.contains("ek-a"))
        XCTAssertTrue(ids.contains("ek-b"))

        let withSibling = TodayItem(
            id: "ek-b",
            title: "Barn",
            start: time(15),
            end: time(16),
            isAllDay: false,
            location: "Barn"
        )
        let missing = TodayItem(
            id: "ek-c",
            title: "Target",
            start: time(17),
            end: time(18),
            isAllDay: false,
            location: "Target"
        )
        let ordered = CalendarTravelBackfill.prioritizedForRetry(
            [withSibling, missing],
            siblingIDs: ids
        )
        XCTAssertEqual(ordered.map(\.id), ["ek-c", "ek-b"])
    }

    func testTimedAppointmentsDropAllDayAndDriveSiblings() {
        let appointment = TodayItem(
            id: "ek-1",
            title: "Dentist",
            start: time(14),
            end: time(15),
            isAllDay: false,
            location: "Clinic"
        )
        let allDay = TodayItem(
            id: "ek-all",
            title: "Holiday",
            start: time(0),
            end: time(23, 59),
            isAllDay: true,
            location: nil
        )
        let drive = TodayItem(
            id: "ek-drive",
            title: ScedraString("Drive to Dentist"),
            start: time(13, 40),
            end: time(14),
            isAllDay: false,
            location: "Clinic",
            notes: """
            \(EventNotes.marker)
            \(DriveTimeLogic.driveMarker)
            """
        )
        let timed = CalendarTravelBackfill.timedAppointments([drive, allDay, appointment, appointment])
        XCTAssertEqual(timed.map(\.id), ["ek-1"])

        let first = TodayItem(
            id: "ek-recur",
            title: "Class",
            start: time(9),
            end: time(10),
            isAllDay: false,
            location: "School"
        )
        let second = TodayItem(
            id: "ek-recur",
            title: "Class",
            start: time(14),
            end: time(15),
            isAllDay: false,
            location: "School"
        )
        let occurrences = CalendarTravelBackfill.timedOccurrences([first, second, drive])
        XCTAssertEqual(occurrences.count, 2)
        XCTAssertEqual(occurrences.map(\.occurrenceKey), [first.occurrenceKey, second.occurrenceKey])
    }

    func testDestinationQueryAndNeedsTravelRetry() {
        let street = TodayItem(
            id: "ek-1",
            title: "Riding",
            start: time(14),
            end: time(15),
            isAllDay: false,
            location: nil,
            notes: "Meet at 27210 Altamont Rd, Los Altos Hills"
        )
        XCTAssertTrue(
            CalendarTravelBackfill.destinationQuery(for: street)?
                .localizedCaseInsensitiveContains("Altamont") == true
        )
        XCTAssertTrue(CalendarTravelBackfill.needsTravelRetry(street))

        let pinned = TodayItem(
            id: "ek-2",
            title: "Riding",
            start: time(14),
            end: time(15),
            isAllDay: false,
            location: "Westwind",
            latitude: 37.3576,
            longitude: -122.1503
        )
        XCTAssertFalse(CalendarTravelBackfill.needsTravelRetry(pinned, hasDriveSibling: true))
        XCTAssertTrue(CalendarTravelBackfill.needsTravelRetry(pinned, hasDriveSibling: false))
        XCTAssertFalse(CalendarTravelBackfill.shouldEstimate(allDay))
    }

    private var allDay: TodayItem {
        TodayItem(
            id: "all",
            title: "Holiday",
            start: time(0),
            end: time(23),
            isAllDay: true,
            location: "Home"
        )
    }

    func testSkipsMissingScedraIdentifierAlwaysFalse() {
        let apple = TodayItem(
            id: "ek-apple",
            title: "Meeting",
            start: time(10),
            end: time(11),
            isAllDay: false,
            location: "Office"
        )
        XCTAssertFalse(CalendarTravelBackfill.skipsMissingScedraIdentifier(apple))
    }
}
