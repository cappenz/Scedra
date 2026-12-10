import XCTest
@testable import Scedra

/// Batch D: AnalyticsManager public event wrappers and privacy guards.
final class ScedraCoverageAnalyticsSurfaceTests: XCTestCase {
    private var suiteName = ""
    private var previousDefaults: UserDefaults?
    private var previousSDK: ((Bool) -> Void)?

    override func setUp() {
        super.setUp()
        suiteName = "scedra.analytics.surface.\(UUID().uuidString)"
        previousDefaults = AnalyticsManager.defaults
        previousSDK = AnalyticsManager.applySDKConsent
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        AnalyticsManager.defaults = suite
        AnalyticsManager.applySDKConsent = { _ in }
    }

    override func tearDown() {
        AnalyticsManager.setEnabled(false)
        if let previousSDK { AnalyticsManager.applySDKConsent = previousSDK }
        if let previousDefaults { AnalyticsManager.defaults = previousDefaults }
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testEventWrappersStaySilentUntilConsentAndStillSanitizeCategories() {
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: false, sdkStarted: false))

        AnalyticsManager.schedulingStarted(method: "voice")
        AnalyticsManager.schedulingCompleted(travelRequested: true, conflictDetected: false)
        AnalyticsManager.schedulingFailed(category: "calendar_access")
        AnalyticsManager.eventCreated(travelRequested: false)
        AnalyticsManager.eventEdited()
        AnalyticsManager.eventDeleted()
        AnalyticsManager.locationSearchStarted()
        AnalyticsManager.locationSearchCompleted(found: true, optionCount: 9, durationMs: 40, autoSelected: false)
        AnalyticsManager.locationSearchFailed(category: "no_match", durationMs: 12)
        AnalyticsManager.locationOptionsPresented(count: 3)
        AnalyticsManager.locationOptionSelected()
        AnalyticsManager.travelCalculationStarted(mode: "drive")
        AnalyticsManager.travelCalculationCompleted(mode: "drive", durationMs: 100)
        AnalyticsManager.travelCalculationFailed(mode: "transit", category: "timeout", durationMs: 8)
        AnalyticsManager.driveTimeAdded(mode: "drive")
        AnalyticsManager.taskCreated()
        AnalyticsManager.taskViewed()
        AnalyticsManager.taskCompleted()
        AnalyticsManager.taskDeleted()
        AnalyticsManager.aiStarted(kind: "schedule_parse")
        AnalyticsManager.aiCompleted(kind: "schedule_parse", durationMs: 55)
        AnalyticsManager.aiFailed(kind: "schedule_parse", category: "no_text", durationMs: 3)
        AnalyticsManager.calendarPermission(access: "full", granted: true)
        AnalyticsManager.appOpened()

        // Still off — wrappers must not flip consent.
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertTrue(AnalyticsManager.needsPrompt)

        let capped = AnalyticsManager.sanitized([
            "options_count": 99,
            "mode": "drive",
            "error_category": "timeout",
            "kind": "schedule_parse",
            "query": "dentist at noon"
        ])
        XCTAssertEqual(capped["options_count"] as? Int, 5)
        XCTAssertEqual(capped["mode"] as? String, "drive")
        // Listed categories stay; private keys are dropped.
        XCTAssertEqual(capped["error_category"] as? String, "timeout")
        XCTAssertEqual(capped["kind"] as? String, "schedule_parse")
        XCTAssertNil(capped["query"])

        let withSession = AnalyticsManager.outgoingProperties([
            "$session_id": "abc",
            "query": "secret"
        ])
        XCTAssertEqual(withSession["$session_id"] as? String, "abc")
        XCTAssertNil(withSession["query"])
    }

    func testAllowThenDenyDoesNotFlushPrivateKeysThroughOutgoingProperties() {
        // Consent suite only — applySDKConsent is a no-op so PostHog never starts.
        AnalyticsManager.setEnabled(true)
        XCTAssertTrue(AnalyticsManager.isEnabled)
        AnalyticsManager.setEnabled(false)
        XCTAssertFalse(AnalyticsManager.isEnabled)

        let outgoing = AnalyticsManager.outgoingProperties([
            "input_method": "type",
            "title": "Secret appointment",
            "latitude": 37.4,
            "$device_type": "Mobile",
            "$geoip_disable": false
        ])
        XCTAssertEqual(outgoing["input_method"] as? String, "type")
        XCTAssertEqual(outgoing["$device_type"] as? String, "Mobile")
        XCTAssertEqual(outgoing["$geoip_disable"] as? Bool, true)
        XCTAssertNil(outgoing["title"])
        XCTAssertNil(outgoing["latitude"])
    }

    func testSchedulingCategoriesStayClosedSet() {
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.noAccess),
            "calendar_access"
        )
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.missingDateOrTime),
            "missing_time"
        )
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.saveFailed("x")),
            "save_failed"
        )
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.deleteFailed("x")),
            "delete_failed"
        )
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.travelBlocksFailed(savedID: "ek-1")),
            "travel_blocks"
        )
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: NSError(domain: "x", code: 1)),
            "unknown"
        )
    }
}
