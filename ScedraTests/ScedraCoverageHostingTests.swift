import SwiftUI
import UIKit
import XCTest
@testable import Scedra

/// Batch G: UIHostingController smoke tests — layout/non-crash only, meaningful size asserts.
@MainActor
final class ScedraCoverageHostingTests: XCTestCase {
    func testDayTimelineHostsOverlappingAndCompactBlocks() {
        let cal = Calendar.current
        let day = cal.startOfDay(for: cal.date(from: DateComponents(year: 2026, month: 6, day: 12))!)
        func t(_ h: Int, _ m: Int = 0) -> Date {
            day.addingTimeInterval(TimeInterval(h * 3600 + m * 60))
        }
        let items = [
            TodayItem(id: "1", title: "Drive to Clinic", start: t(9), end: t(9, 20), isAllDay: false, location: nil),
            TodayItem(id: "2", title: "Dentist", start: t(9, 20), end: t(10, 20), isAllDay: false, location: "Clinic"),
            TodayItem(id: "3", title: "Overlap A", start: t(13), end: t(14), isAllDay: false, location: nil),
            TodayItem(id: "4", title: "Overlap B", start: t(13, 30), end: t(14, 30), isAllDay: false, location: nil),
            TodayItem(id: "5", title: "Quick call", start: t(16), end: t(16, 5), isAllDay: false, location: nil)
        ]
        let view = DayTimelineView(
            day: day,
            items: items,
            onSelect: { _ in },
            onDelete: { _ in },
            onShiftDay: { _ in }
        )
        .frame(width: 390, height: 640)
        let size = hostSize(view)
        XCTAssertGreaterThan(size.width, 300)
        XCTAssertGreaterThan(size.height, 400)
    }

    func testSettingsViewHostsWithInjectedDefaults() {
        let view = SettingsView()
            .environment(OnboardingGuide(store: MemoryOnboardingStore()))
            .frame(width: 390, height: 800)
        let size = hostSize(view)
        XCTAssertGreaterThan(size.width, 300)
        XCTAssertGreaterThan(size.height, 500)
    }

    func testTasksTabHostsEmptyRepository() {
        let calendar = CalendarStore()
        let tasks = TaskRepository(store: MemoryTaskStore())
        let view = TasksTabView(calendar: calendar, tasks: tasks)
            .environment(OnboardingGuide(store: MemoryOnboardingStore()))
            .frame(width: 390, height: 700)
        let size = hostSize(view)
        XCTAssertGreaterThan(size.width, 300)
        XCTAssertGreaterThan(size.height, 400)
    }

    func testHomeGapCardHostsStayOutSuggestion() throws {
        let now = Date()
        let first = HomeGapStop(
            id: "a",
            title: "Dentist",
            place: "Clinic",
            officialStart: now,
            officialEnd: now.addingTimeInterval(3_600),
            extraBeforeMinutes: 0,
            extraAfterMinutes: 0,
            usesHome: false
        )
        let second = HomeGapStop(
            id: "b",
            title: "Riding",
            place: "Barn",
            officialStart: now.addingTimeInterval(4_800),
            officialEnd: now.addingTimeInterval(8_400),
            extraBeforeMinutes: 0,
            extraAfterMinutes: 0,
            usesHome: false
        )
        let suggestion = try XCTUnwrap(
            HomeGapLogic.suggestion(
                first: first,
                second: second,
                minutes: HomeGapMinutes(aToHome: 20, homeToB: 20, aToB: 10),
                leavingHomeBuffer: 5,
                walkMinutes: 15,
                minHomeMinutes: 20
            )
        )
        XCTAssertEqual(suggestion.kind, .stayOut)
        let view = HomeGapCard(suggestion: suggestion)
            .frame(width: 360, height: 180)
        let size = hostSize(view)
        XCTAssertGreaterThan(size.width, 200)
        XCTAssertGreaterThan(size.height, 80)
    }

    func testTaskEditorHostsCreateSession() {
        let session = TaskEditorSession.create(ScedraTask(title: "New task", estimatedDurationMinutes: 30))
        let view = TaskEditorView(
            session: session,
            busy: [],
            onSave: { _ in },
            onDelete: nil
        )
        .frame(width: 390, height: 700)
        let size = hostSize(view)
        XCTAssertGreaterThan(size.width, 300)
        XCTAssertGreaterThan(size.height, 400)
    }

    private func hostSize<V: View>(_ view: V) -> CGSize {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let size = host.sizeThatFits(in: CGSize(width: 402, height: 2_000))
        window.isHidden = true
        return size
    }
}
