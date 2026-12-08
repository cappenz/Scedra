import XCTest
@testable import Scedra

/// Batch E: Task examples, schedule/pin clears, PlaceMemory choices, draft remembered places.
final class ScedraCoverageTasksMemoryTests: XCTestCase {
    private var suiteName = ""
    private var previousDefaults: UserDefaults?

    override func setUp() {
        super.setUp()
        suiteName = "scedra.tasks.memory.\(UUID().uuidString)"
        previousDefaults = PlaceMemory.defaults
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        PlaceMemory.defaults = suite
    }

    override func tearDown() {
        if let previousDefaults { PlaceMemory.defaults = previousDefaults }
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testTaskExamplesMakeDistinctDraftTasks() {
        let call = TaskExample.callDentist.makeTask()
        XCTAssertEqual(call.title, ScedraString("Call dentist"))
        XCTAssertEqual(call.estimatedDurationMinutes, 10)
        XCTAssertFalse(call.allowedOverlaps.isEmpty)

        let homework = TaskExample.chemistryHomework.makeTask()
        XCTAssertTrue(homework.title.localizedCaseInsensitiveContains("chemistry"))
        XCTAssertGreaterThan(homework.estimatedDurationMinutes, 10)

        let groceries = TaskExample.buyGroceries.makeTask()
        XCTAssertTrue(groceries.title.localizedCaseInsensitiveContains("grocer"))
        XCTAssertEqual(TaskExample.allCases.count, 3)
    }

    func testClearScheduleAndPinKeepIdentity() {
        var task = ScedraTask(
            title: "Homework",
            estimatedDurationMinutes: 40,
            location: "Library",
            locationLatitude: 37.44,
            locationLongitude: -122.14,
            calendarEventIdentifier: "ek-task-1"
        )
        task.applyPlacement(start: Date().addingTimeInterval(3_600))
        XCTAssertNotNil(task.scheduledStart)
        XCTAssertTrue(task.hasPinnedPlace)

        task.clearResolvedPin()
        XCTAssertNil(task.locationLatitude)
        XCTAssertNil(task.locationLongitude)
        XCTAssertEqual(task.location, "Library")

        task.clearSchedule()
        XCTAssertNil(task.scheduledStart)
        XCTAssertNil(task.scheduledEnd)
        XCTAssertNil(task.calendarEventIdentifier)
    }

    func testRememberChoiceRequiresPinAndIsPreferredForSameQuery() {
        PlaceMemory.rememberChoice(
            query: "Safeway Menlo Park",
            location: "Safeway · 525 El Camino Real",
            latitude: nil,
            longitude: nil
        )
        XCTAssertNil(PlaceMemory.place(forQuery: "Safeway Menlo Park"))

        PlaceMemory.rememberChoice(
            query: "Safeway Menlo Park",
            location: "Safeway · 525 El Camino Real",
            latitude: 37.451,
            longitude: -122.181
        )
        let choice = PlaceMemory.place(forQuery: "Safeway Menlo Park")
        XCTAssertEqual(choice?.location, "Safeway · 525 El Camino Real")
        XCTAssertEqual(choice?.latitude, 37.451)
        XCTAssertEqual(choice?.longitude, -122.181)
    }

    func testDraftAndTaskApplyRememberedPlace() {
        let remembered = RememberedPlace(
            location: "Westwind Community Barn · 27210 Altamont Rd",
            latitude: 37.3576,
            longitude: -122.1503
        )
        var draft = DraftEvent(
            title: "Riding",
            start: Date(),
            durationMinutes: 60,
            durationAssumed: false,
            location: "",
            sourceText: "riding",
            hasDate: true,
            hasTime: true
        )
        draft.applyRememberedPlace(remembered)
        XCTAssertEqual(draft.resolvedLocation, remembered.location)
        XCTAssertEqual(draft.locationLatitude, 37.3576)
        XCTAssertEqual(draft.location, remembered.location)

        var task = ScedraTask(title: "Riding lesson", estimatedDurationMinutes: 60)
        task.applyRememberedPlace(remembered)
        XCTAssertEqual(task.location, remembered.location)
        XCTAssertTrue(task.hasPinnedPlace)
    }

    @MainActor
    func testRepositoryPlacesAroundCalendarBusyAndBuildsBusyBlocks() async throws {
        let writer = MemoryTaskCalendarWriter()
        let repo = TaskRepository(store: MemoryTaskStore())
        let day = Calendar.current.startOfDay(for: Date())
        let standupStart = Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: day)!
        let standupEnd = standupStart.addingTimeInterval(1_800)
        let now = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
        let busy = [
            TaskBusyBlock(
                start: standupStart,
                end: standupEnd,
                kind: .meeting,
                title: "Standup"
            )
        ]
        let homework = ScedraTask(title: "Homework", estimatedDurationMinutes: 40)
        await repo.placeAndSave(
            homework,
            writer: writer,
            busy: busy,
            now: now,
            honorSchedule: false
        )
        let placed = try XCTUnwrap(repo.openTasks.first)
        XCTAssertNotNil(placed.scheduledStart)
        XCTAssertNotNil(placed.calendarEventIdentifier)
        XCTAssertEqual(writer.upserts.count, 1)
        XCTAssertLessThan(placed.scheduledEnd ?? .distantFuture, standupStart)

        let item = TodayItem(
            id: "ek-standup",
            title: "Standup",
            start: standupStart,
            end: standupEnd,
            isAllDay: false,
            location: nil
        )
        let fromCalendar = TaskAvailability.busyBlocks(from: [item])
        XCTAssertEqual(fromCalendar.count, 1)
        // Plain calendar titles (e.g. "Standup") infer as focused work, not meeting.
        XCTAssertEqual(fromCalendar[0].kind, .focusedWork)
        XCTAssertFalse(fromCalendar[0].isTaskPlacement)
    }
}
