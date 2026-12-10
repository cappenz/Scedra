import Foundation
import os
@_spi(PostHogInternal) import PostHog

/// Product analytics. One PostHog setup for the whole app.
///
/// No accounts exist, so this never calls `identify` and never sends names,
/// places, transcripts, coordinates, or contacts. Repeat events share an
/// installation identifier the SDK stores on the device — that is not a name
/// and is not fully anonymous.
///
/// **Sessions vs Activity:** PostHog attaches `$session_id` on capture. Our
/// `beforeSend` sanitizer must preserve that key (and `$window_id`); stripping
/// it leaves events in Activity but empty Sessions. Call `startSession()` after
/// setup and when the scene becomes active so session rotation still works with
/// swizzling disabled.
enum AnalyticsManager {
    static let consentKey = "scedra.analytics.enabled"
    /// "allow" or "deny". Missing means the first-launch prompt has not been answered.
    static let choiceKey = "scedra.analytics.choice"
    /// Set after the first successful Confirm so activation is measurable once.
    static let firstEventCreatedKey = "scedra.analytics.first_event_created"
    /// Set on first `app_opened` after consent so later opens count as returning.
    static let hasOpenedKey = "scedra.analytics.has_opened"

    /// Tests point this at a suite. The app uses standard defaults.
    static var defaults: UserDefaults = .standard
    /// Tests set this before setup so traffic stays in-process. The app leaves it nil.
    static var sessionConfiguration: URLSessionConfiguration?
    /// Tests replace this so a consent check does not start PostHog.
    static var applySDKConsent: (Bool) -> Void = { enabled in
        if enabled {
            start()
            syncOptOut()
            ensureSession()
            PostHogSDK.shared.flush()
        } else {
            if didStart {
                PostHogSDK.shared.optOut()
            }
            discardQueuedEvents()
        }
    }

    /// Public project token. Not a secret API key.
    static let projectToken = "phc_qjoF3wAtFrEws5vDLyMJQHF4ehpGabsHo9t4e8Z7vcgS"

    /// Confirmed against PostHog: this token is accepted on US and rejected on EU.
    static let host = "https://us.i.posthog.com"

    /// Device fields the SDK may attach. Phone name, hardware model, and
    /// IP-derived place are not included.
    static let deviceKeys: Set<String> = [
        "$os", "$os_name", "$os_version", "$app_version", "$app_build", "$device_type"
    ]

    /// Session keys the SDK stamps. Must survive `beforeSend` sanitization.
    static let sessionKeys: Set<String> = ["$session_id", "$window_id"]

    /// Passed straight into `PostHogConfig.sessionReplay`. Kept false.
    static let sessionReplayEnabled = false

    private static let lock = NSLock()
    private static var didStart = false
    private static var schedulingStartedAt: Date?
    private static var schedulingMethod = "other"
    private static var lastCalendarAccess: String?
    private static var lastPermissionKey: String?
    private static var didNoteOnboardingStart = false
    private static var didNoteOnboardingFinish = false
    private static var lastAppOpen = Date.distantPast
    private static var lastStepEventKey: String?
    private static let log = Logger(subsystem: "appenz.Scedra", category: "analytics")

    /// On only after an explicit yes. A missing key is off.
    static var isEnabled: Bool {
        defaults.object(forKey: consentKey) != nil
            && defaults.bool(forKey: consentKey)
    }

    /// First launch, until they tap Yes or No, or turn the Settings switch.
    static var needsPrompt: Bool {
        needsPrompt(
            choice: defaults.string(forKey: choiceKey),
            consentStored: defaults.object(forKey: consentKey) != nil
        )
    }

    static func needsPrompt(choice: String?, consentStored: Bool) -> Bool {
        if let choice, !choice.isEmpty { return false }
        return !consentStored
    }

    static var hasCreatedFirstEvent: Bool {
        defaults.bool(forKey: firstEventCreatedKey)
    }

    static func allow() {
        setEnabled(true)
        appOpened(kind: "cold")
    }

    static func deny() {
        setEnabled(false)
    }

    /// Swipe-down on the prompt counts as no.
    static func declineIfUndecided() {
        guard needsPrompt else { return }
        deny()
    }

    /// Starts PostHog only when they have already allowed analytics.
    static func startIfAllowed() {
        guard isEnabled else { return }
        start()
        syncOptOut()
        ensureSession()
    }

    /// Safe to call more than once. Does not wait on the network.
    static func start() {
        lock.lock()
        let already = didStart
        if !already { didStart = true }
        lock.unlock()
        guard !already else { return }

        let config = PostHogConfig(projectToken: projectToken, host: host)
        if let sessionConfiguration {
            config.urlSessionConfiguration = sessionConfiguration
        }
        // Scedra stores the choice. The SDK's own saved opt-out must not
        // override the Settings switch on the next launch.
        config.optOut = !isEnabled
        config.persistOptOut = false
        // Keep autocapture off; we own named events. Session IDs still rotate on
        // app open/background with swizzling disabled (SDK session manager).
        config.captureApplicationLifecycleEvents = false
        config.captureScreenViews = false
        config.captureElementInteractions = false
        config.sessionReplay = sessionReplayEnabled
        config.surveys = false
        config.enableSwizzling = false
        config.preloadFeatureFlags = false
        config.sendFeatureFlagEvent = false
        config.personProfiles = .always
        // Send each event promptly so opens are visible in PostHog without waiting
        // for the default 20-event / 30s batch threshold.
        config.flushAt = 1
        #if DEBUG
        config.debug = true
        #else
        config.debug = false
        #endif
        config.disableGeoIp = true
        config.setBeforeSend { event in
            guard eventNames.contains(event.event) else {
                diagnose("drop unlisted event \(event.event)")
                return nil
            }
            guard isEnabled else { return nil }
            event.properties = outgoingProperties(event.properties)
            return event
        }
        PostHogSDK.shared.setup(config)
        diagnose("sdk started flushAt=1 geoip=off replay=off")
    }

    static func setEnabled(_ enabled: Bool) {
        defaults.set(enabled ? "allow" : "deny", forKey: choiceKey)
        defaults.set(enabled, forKey: consentKey)
        applySDKConsent(enabled)
    }

    /// True only when this launch has already started PostHog and consent is on.
    static func shouldCapture(enabled: Bool, sdkStarted: Bool) -> Bool {
        enabled && sdkStarted
    }

    /// The identifier PostHog already stored for this install.
    /// Does not call `setup`, opt in, or create an ID.
    static func existingInstallationIdentifier() -> String? {
        let live = PostHogSDK.shared.getDistinctId()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !live.isEmpty { return live }
        guard let directory = postHogStorageDirectory() else { return nil }
        return installationIdentifier(in: directory)
    }

    private static func syncOptOut() {
        guard didStart, isEnabled, PostHogSDK.shared.isOptOut() else { return }
        PostHogSDK.shared.optIn()
    }

    /// Ensures the SDK has an active `$session_id` for the Sessions product.
    static func ensureSession() {
        guard didStart, isEnabled else { return }
        if PostHogSDK.shared.getSessionId() == nil {
            PostHogSDK.shared.startSession()
            diagnose("startSession")
        }
    }

    /// Test hook: flush queued captures without changing consent.
    static func flushForTests() {
        guard didStart else { return }
        PostHogSDK.shared.flush()
    }

    /// Test hook: close the shared SDK and clear process-local flags so `start()`
    /// can bind a gated `URLSessionConfiguration`. The app host may already have
    /// called `startIfAllowed()` with the ungated session.
    static func resetSDKForTests() {
        lock.lock()
        let started = didStart
        didStart = false
        schedulingStartedAt = nil
        schedulingMethod = "other"
        lastCalendarAccess = nil
        lastPermissionKey = nil
        didNoteOnboardingStart = false
        didNoteOnboardingFinish = false
        lastAppOpen = .distantPast
        lastStepEventKey = nil
        lock.unlock()
        if started {
            PostHogSDK.shared.close()
        }
    }

    /// - Parameter kind: `cold` for process start / consent allow; `warm` for scene resume.
    static func appOpened(kind: String = "warm") {
        guard isEnabled, didStart else { return }
        let now = Date()
        guard now.timeIntervalSince(lastAppOpen) > 2 else {
            diagnose("debounce app_opened")
            return
        }
        lastAppOpen = now
        ensureSession()
        let returning = defaults.bool(forKey: hasOpenedKey)
        defaults.set(true, forKey: hasOpenedKey)
        capture("app_opened", [
            "launch_kind": kind,
            "is_returning": returning
        ])
    }

    static func onboardingStarted() {
        guard !didNoteOnboardingStart else { return }
        didNoteOnboardingStart = true
        capture("onboarding_started", [:])
    }

    static func onboardingCompleted() {
        guard !didNoteOnboardingFinish else { return }
        didNoteOnboardingFinish = true
        capture("onboarding_completed", [:])
    }

    /// Checklist step finished for real (not skip). `step` is home|event|task.
    static func onboardingStepCompleted(step: String) {
        noteStep(event: "onboarding_step_completed", step: step)
    }

    /// Checklist step skipped. `step` is home|event|task.
    static func onboardingStepSkipped(step: String) {
        noteStep(event: "onboarding_step_skipped", step: step)
    }

    private static func noteStep(event: String, step: String) {
        let key = "\(event)|\(step)"
        guard key != lastStepEventKey else { return }
        lastStepEventKey = key
        capture(event, ["step": step])
    }

    static func calendarPermission(access: String, granted: Bool) {
        let key = "\(access)|\(granted)"
        guard key != lastCalendarAccess else { return }
        lastCalendarAccess = key
        capture("calendar_permission_result", ["access": access, "granted": granted])
    }

    /// Non-calendar permission outcomes (location, notifications, …). Closed `access` tokens only.
    static func permissionResult(access: String, granted: Bool) {
        let key = "perm|\(access)|\(granted)"
        guard key != lastPermissionKey else { return }
        lastPermissionKey = key
        capture("permission_result", ["access": access, "granted": granted])
    }

    static func schedulingStarted(method: String) {
        schedulingStartedAt = Date()
        schedulingMethod = method
        capture("scheduling_started", ["input_method": method])
    }

    static func schedulingCompleted(travelRequested: Bool, conflictDetected: Bool) {
        capture("scheduling_completed", [
            "input_method": schedulingMethod,
            "duration_ms": elapsed(since: schedulingStartedAt),
            "travel_requested": travelRequested,
            "conflict_detected": conflictDetected,
            "success": true
        ])
        schedulingStartedAt = nil
    }

    static func schedulingFailed(category: String) {
        capture("scheduling_failed", [
            "input_method": schedulingMethod,
            "duration_ms": elapsed(since: schedulingStartedAt),
            "error_category": category,
            "success": false
        ])
        schedulingStartedAt = nil
    }

    static func eventCreated(travelRequested: Bool) {
        let first = !defaults.bool(forKey: firstEventCreatedKey)
        if first {
            defaults.set(true, forKey: firstEventCreatedKey)
        }
        capture("event_created", [
            "input_method": schedulingMethod,
            "travel_requested": travelRequested,
            "is_first": first
        ])
        if first {
            capture("first_event_created", [
                "input_method": schedulingMethod,
                "travel_requested": travelRequested
            ])
        }
    }

    static func eventEdited() {
        capture("event_edited", [:])
    }

    static func eventDeleted() {
        capture("event_deleted", [:])
    }

    static func locationSearchStarted() {
        capture("location_search_started", [:])
    }

    static func locationSearchCompleted(found: Bool, optionCount: Int, durationMs: Int, autoSelected: Bool) {
        capture("location_search_completed", [
            "found": found,
            "multiple_options": optionCount > 1,
            "options_count": min(optionCount, 5),
            "duration_ms": durationMs,
            "auto_selected": autoSelected,
            "success": true
        ])
    }

    static func locationSearchFailed(category: String, durationMs: Int) {
        capture("location_search_failed", [
            "error_category": category,
            "duration_ms": durationMs,
            "success": false
        ])
    }

    static func locationOptionsPresented(count: Int) {
        capture("location_options_presented", ["options_count": min(max(count, 0), 5)])
    }

    static func locationOptionSelected() {
        capture("location_option_selected", [:])
    }

    static func travelCalculationStarted(mode: String) {
        capture("travel_time_calculation_started", ["mode": mode])
    }

    static func travelCalculationCompleted(mode: String, durationMs: Int) {
        capture("travel_time_calculation_completed", [
            "mode": mode,
            "duration_ms": durationMs,
            "success": true
        ])
    }

    static func travelCalculationFailed(mode: String, category: String, durationMs: Int) {
        capture("travel_time_calculation_failed", [
            "mode": mode,
            "error_category": category,
            "duration_ms": durationMs,
            "success": false
        ])
    }

    static func driveTimeAdded(mode: String) {
        capture("drive_time_added", ["mode": mode])
    }

    static func taskCreated() {
        capture("task_created", [:])
    }

    static func taskViewed() {
        capture("task_viewed", [:])
    }

    static func taskCompleted() {
        capture("task_completed", [:])
    }

    static func taskDeleted() {
        capture("task_deleted", [:])
    }

    static func featureUsed(_ feature: String) {
        capture("feature_used", ["feature": feature])
    }

    static func aiStarted(kind: String) {
        capture("ai_processing_started", ["kind": kind])
    }

    static func aiCompleted(kind: String, durationMs: Int) {
        capture("ai_processing_completed", [
            "kind": kind,
            "duration_ms": durationMs,
            "success": true
        ])
    }

    static func aiFailed(kind: String, category: String, durationMs: Int) {
        capture("ai_processing_failed", [
            "kind": kind,
            "error_category": category,
            "duration_ms": durationMs,
            "success": false
        ])
    }

    static func schedulingCategory(for error: Error) -> String {
        switch error {
        case CalendarStoreError.noAccess:
            return "calendar_access"
        case CalendarStoreError.noCalendar:
            return "no_calendar"
        case CalendarStoreError.missingDateOrTime:
            return "missing_time"
        case CalendarStoreError.saveFailed:
            return "save_failed"
        case CalendarStoreError.deleteFailed:
            return "delete_failed"
        case CalendarStoreError.travelBlocksFailed:
            return "travel_blocks"
        default:
            return "unknown"
        }
    }

    /// Properties that leave the device. Preserves SDK session keys so the
    /// Sessions product can group Activity events.
    static func outgoingProperties(_ properties: [String: Any]) -> [String: Any] {
        var clean = sanitized(properties)
        for (key, value) in properties {
            if key == "$process_person_profile" {
                if value is Bool { clean[key] = value }
                continue
            }
            if sessionKeys.contains(key), let text = value as? String, !text.isEmpty {
                clean[key] = text
                continue
            }
            guard deviceKeys.contains(key), let safe = boundedDeviceValue(value) else { continue }
            clean[key] = safe
        }
        clean["$geoip_disable"] = true
        return clean
    }

    /// Drops unknown keys. Closed string sets replace free text with a fixed token.
    static func sanitized(_ properties: [String: Any]) -> [String: Any] {
        var clean: [String: Any] = [:]
        for (key, value) in properties where allowedKeys.contains(key) && key != "environment" {
            if let safe = constrained(key: key, value: value) {
                clean[key] = safe
            }
        }
        clean["environment"] = environment
        return clean
    }

    static func installationIdentifier(in directory: URL) -> String? {
        if let distinct = readPostHogString(named: "posthog.distinctId", in: directory) {
            return distinct
        }
        return readPostHogString(named: "posthog.anonymousId", in: directory)
    }

    static func discardQueuedEvents(at root: URL) {
        for name in queuedEventFolders {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    static let eventNames: Set<String> = [
        "app_opened",
        "onboarding_started", "onboarding_completed",
        "onboarding_step_completed", "onboarding_step_skipped",
        "calendar_permission_result", "permission_result",
        "scheduling_started", "scheduling_completed", "scheduling_failed",
        "event_created", "first_event_created", "event_edited", "event_deleted",
        "location_search_started", "location_search_completed", "location_search_failed",
        "location_options_presented", "location_option_selected",
        "travel_time_calculation_started", "travel_time_calculation_completed",
        "travel_time_calculation_failed",
        "drive_time_added",
        "task_created", "task_viewed", "task_completed", "task_deleted",
        "feature_used",
        "ai_processing_started", "ai_processing_completed", "ai_processing_failed"
    ]

    private static let allowedKeys: Set<String> = [
        "input_method", "success", "duration_ms", "travel_requested", "conflict_detected",
        "found", "multiple_options", "options_count", "auto_selected", "error_category",
        "mode", "environment", "access", "granted", "kind",
        "step", "launch_kind", "is_returning", "is_first", "feature"
    ]

    private static let inputMethods: Set<String> = ["voice", "photo", "type", "other"]
    private static let travelModes: Set<String> = ["drive", "transit", "walk"]
    private static let errorCategories: Set<String> = [
        "calendar_access", "no_calendar", "missing_time", "save_failed", "delete_failed",
        "travel_blocks", "unknown", "unreadable", "cancelled", "no_match", "invalid", "no_route",
        "timeout", "no_text"
    ]
    private static let accessValues: Set<String> = [
        "full", "write_only", "denied", "unknown",
        "location", "notifications", "microphone", "speech", "camera", "photos"
    ]
    private static let processingKinds: Set<String> = ["schedule_parse", "photo_text"]
    private static let steps: Set<String> = ["home", "event", "task", "welcome"]
    private static let launchKinds: Set<String> = ["cold", "warm"]
    private static let features: Set<String> = [
        "capture_voice", "capture_photo", "capture_type",
        "calendar_tab", "tasks_tab", "settings", "drive_time", "place_search"
    ]

    private static var environment: String {
        #if DEBUG
        "development"
        #else
        "production"
        #endif
    }

    private static func elapsed(since start: Date?) -> Int {
        guard let start else { return 0 }
        return max(0, Int(Date().timeIntervalSince(start) * 1000))
    }

    private static func capture(_ event: String, _ properties: [String: Any]) {
        guard shouldCapture(enabled: isEnabled, sdkStarted: didStart) else { return }
        guard eventNames.contains(event) else { return }
        diagnose("capture \(event) \(sanitized(properties))")
        PostHogSDK.shared.capture(event, properties: sanitized(properties))
    }

    private static func diagnose(_ message: String) {
        #if DEBUG
        log.debug("\(message, privacy: .public)")
        #endif
    }

    private static func discardQueuedEvents() {
        guard let root = postHogStorageDirectory() else { return }
        discardQueuedEvents(at: root)
    }

    private static let queuedEventFolders = [
        "posthog.queueFolder.uuid",
        "posthog.queueFolder",
        "posthog.queue.plist",
        "posthog.replayFolder.uuid",
        "posthog.replayFolder",
        "posthog.replayBufferFolder",
        "posthog.logsFolder"
    ]

    private static func postHogStorageDirectory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.posthog.unknown"
        return base
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent(projectToken, isDirectory: true)
    }

    private static func readPostHogString(named file: String, in directory: URL) -> String? {
        let url = directory.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        let raw: String?
        if let text = json as? String {
            raw = text
        } else if let object = json as? [String: Any] {
            raw = object[file] as? String
        } else {
            raw = nil
        }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func constrained(key: String, value: Any) -> Any? {
        switch key {
        case "input_method":
            return token(value, allowed: inputMethods, fallback: "other")
        case "mode":
            return token(value, allowed: travelModes, fallback: "unknown")
        case "error_category":
            return token(value, allowed: errorCategories, fallback: "unknown")
        case "access":
            return token(value, allowed: accessValues, fallback: "unknown")
        case "kind":
            return token(value, allowed: processingKinds, fallback: "unknown")
        case "step":
            return token(value, allowed: steps, fallback: "home")
        case "launch_kind":
            return token(value, allowed: launchKinds, fallback: "warm")
        case "feature":
            return token(value, allowed: features, fallback: "settings")
        case "success", "travel_requested", "conflict_detected", "found",
             "multiple_options", "auto_selected", "granted", "is_returning", "is_first":
            return value as? Bool
        case "duration_ms":
            return nonNegativeInt(value)
        case "options_count":
            guard let number = nonNegativeInt(value) else { return nil }
            return min(number, 5)
        default:
            return nil
        }
    }

    private static func token(_ value: Any, allowed: Set<String>, fallback: String) -> String {
        guard let text = value as? String, allowed.contains(text) else { return fallback }
        return text
    }

    private static func nonNegativeInt(_ value: Any) -> Int? {
        if value is Bool { return nil }
        if let number = value as? Int, number >= 0 { return number }
        return nil
    }

    /// Short device fields only. Drops names, emails, and multi-line text.
    static func boundedDeviceValue(_ value: Any) -> Any? {
        if value is Bool { return nil }
        if let number = value as? Int { return number }
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 64,
              !trimmed.contains("@"),
              !trimmed.contains(where: \.isNewline)
        else { return nil }
        return trimmed
    }
}
