import XCTest
import zlib
@testable import Scedra

final class ScedraAnalyticsTests: XCTestCase {
    private var suiteName = ""
    private var previousDefaults: UserDefaults?
    private var previousSDK: ((Bool) -> Void)?

    override func setUp() {
        super.setUp()
        suiteName = "scedra.analytics.tests.\(UUID().uuidString)"
        previousDefaults = AnalyticsManager.defaults
        previousSDK = AnalyticsManager.applySDKConsent
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        AnalyticsManager.defaults = suite
        AnalyticsManager.applySDKConsent = { _ in }
    }

    override func tearDown() {
        if let previousDefaults {
            AnalyticsManager.defaults = previousDefaults
        }
        if let previousSDK {
            AnalyticsManager.applySDKConsent = previousSDK
        }
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testCapturePropertiesStayOnTheAllowlist() {
        let clean = AnalyticsManager.sanitized([
            "input_method": "voice",
            "duration_ms": 40,
            "query": "123 Main Street",
            "latitude": 37.44,
            "title": "Dentist",
            "transcript": "lunch at noon",
            "error_category": "no_match"
        ])
        XCTAssertEqual(clean["input_method"] as? String, "voice")
        XCTAssertEqual(clean["duration_ms"] as? Int, 40)
        XCTAssertEqual(clean["error_category"] as? String, "no_match")
        XCTAssertNil(clean["query"])
        XCTAssertNil(clean["latitude"])
        XCTAssertNil(clean["title"])
        XCTAssertNil(clean["transcript"])
        XCTAssertNil(clean["$set"])
        XCTAssertNil(clean["$set_once"])
        XCTAssertNotNil(clean["environment"])
        XCTAssertFalse(AnalyticsManager.deviceKeys.contains("$device_name"))
        XCTAssertFalse(AnalyticsManager.deviceKeys.contains("$device_model"))
        XCTAssertTrue(AnalyticsManager.deviceKeys.contains("$device_type"))
        XCTAssertTrue(AnalyticsManager.deviceKeys.contains("$os_name"))
        XCTAssertFalse(AnalyticsManager.sessionReplayEnabled)
        XCTAssertFalse(AnalyticsManager.eventNames.contains("$snapshot"))
        XCTAssertFalse(AnalyticsManager.eventNames.contains("$screen"))
        XCTAssertTrue(AnalyticsManager.eventNames.contains("app_opened"))
        let outgoing = AnalyticsManager.outgoingProperties([
            "title": "Dentist",
            "$os_name": "iOS",
            "$device_name": "Ada’s iPhone",
            "$geoip_disable": false,
            "$session_id": "sess-keep-me",
            "$window_id": "win-keep-me",
            "latitude": 1.2
        ])
        XCTAssertEqual(outgoing["$geoip_disable"] as? Bool, true)
        XCTAssertEqual(outgoing["$os_name"] as? String, "iOS")
        // Sessions product needs these SDK keys; sanitizer must not strip them.
        XCTAssertEqual(outgoing["$session_id"] as? String, "sess-keep-me")
        XCTAssertEqual(outgoing["$window_id"] as? String, "win-keep-me")
        XCTAssertNil(outgoing["title"])
        XCTAssertNil(outgoing["$device_name"])
        XCTAssertNil(outgoing["latitude"])
        XCTAssertTrue(AnalyticsManager.eventNames.contains("first_event_created"))
        XCTAssertTrue(AnalyticsManager.eventNames.contains("onboarding_step_completed"))
        XCTAssertTrue(AnalyticsManager.eventNames.contains("onboarding_step_skipped"))
        XCTAssertTrue(AnalyticsManager.eventNames.contains("permission_result"))
        XCTAssertTrue(AnalyticsManager.eventNames.contains("feature_used"))
    }

    func testFreeTextPropertyValuesAreNotSent() {
        let clean = AnalyticsManager.sanitized([
            "error_category": "Event named Dentist at 123 Main",
            "input_method": "charlotte@appenzeller.net",
            "mode": "drive",
            "kind": "photo of a calendar",
            "access": "full",
            "options_count": 99,
            "duration_ms": -5,
            "success": "yes",
            "granted": true
        ])
        XCTAssertEqual(clean["error_category"] as? String, "unknown")
        XCTAssertEqual(clean["input_method"] as? String, "other")
        XCTAssertEqual(clean["mode"] as? String, "drive")
        XCTAssertEqual(clean["kind"] as? String, "unknown")
        XCTAssertEqual(clean["access"] as? String, "full")
        XCTAssertEqual(clean["options_count"] as? Int, 5)
        XCTAssertNil(clean["duration_ms"])
        XCTAssertNil(clean["success"])
        XCTAssertEqual(clean["granted"] as? Bool, true)
        XCTAssertNil(AnalyticsManager.boundedDeviceValue("Ada’s iPhone\nnotes"))
        XCTAssertNil(AnalyticsManager.boundedDeviceValue("ada@example.com"))
        XCTAssertEqual(AnalyticsManager.boundedDeviceValue("iOS") as? String, "iOS")
        XCTAssertEqual(AnalyticsManager.boundedDeviceValue("Mobile") as? String, "Mobile")
    }

    func testAnalyticsStaysOffUntilAnExplicitChoice() {
        XCTAssertTrue(AnalyticsManager.needsPrompt(choice: nil, consentStored: false))
        XCTAssertFalse(AnalyticsManager.needsPrompt(choice: "deny", consentStored: true))
        XCTAssertFalse(AnalyticsManager.needsPrompt(choice: "allow", consentStored: true))
        XCTAssertFalse(AnalyticsManager.needsPrompt(choice: nil, consentStored: true))
    }

    func testFreshInstallCollectsNothingUntilAllow() {
        XCTAssertTrue(AnalyticsManager.needsPrompt)
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: false, sdkStarted: false))
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: false, sdkStarted: true))
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: true, sdkStarted: false))
    }

    func testNoThanksAndDismissalLeaveAnalyticsOff() {
        AnalyticsManager.deny()
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertFalse(AnalyticsManager.needsPrompt)
        XCTAssertEqual(AnalyticsManager.defaults.string(forKey: AnalyticsManager.choiceKey), "deny")
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: AnalyticsManager.isEnabled, sdkStarted: true))

        AnalyticsManager.defaults.removeObject(forKey: AnalyticsManager.choiceKey)
        AnalyticsManager.defaults.removeObject(forKey: AnalyticsManager.consentKey)
        XCTAssertTrue(AnalyticsManager.needsPrompt)
        AnalyticsManager.declineIfUndecided()
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertEqual(AnalyticsManager.defaults.string(forKey: AnalyticsManager.choiceKey), "deny")
        XCTAssertFalse(AnalyticsManager.needsPrompt)
    }

    func testDismissalAfterAllowDoesNotRevokeConsent() {
        AnalyticsManager.allow()
        XCTAssertTrue(AnalyticsManager.isEnabled)
        AnalyticsManager.declineIfUndecided()
        XCTAssertTrue(AnalyticsManager.isEnabled)
        XCTAssertEqual(AnalyticsManager.defaults.string(forKey: AnalyticsManager.choiceKey), "allow")
    }

    func testConsentChangesBothWaysAndPersists() {
        var applied: [Bool] = []
        AnalyticsManager.applySDKConsent = { applied.append($0) }

        AnalyticsManager.setEnabled(true)
        XCTAssertEqual(applied, [true])
        XCTAssertTrue(AnalyticsManager.isEnabled)
        XCTAssertFalse(AnalyticsManager.needsPrompt)

        AnalyticsManager.setEnabled(false)
        XCTAssertEqual(applied, [true, false])
        XCTAssertFalse(AnalyticsManager.isEnabled)
        XCTAssertEqual(AnalyticsManager.defaults.string(forKey: AnalyticsManager.choiceKey), "deny")
        XCTAssertFalse(AnalyticsManager.shouldCapture(enabled: AnalyticsManager.isEnabled, sdkStarted: true))

        AnalyticsManager.setEnabled(true)
        XCTAssertEqual(applied, [true, false, true])
        XCTAssertTrue(AnalyticsManager.isEnabled)
        XCTAssertEqual(AnalyticsManager.defaults.string(forKey: AnalyticsManager.choiceKey), "allow")
        XCTAssertTrue(AnalyticsManager.shouldCapture(enabled: AnalyticsManager.isEnabled, sdkStarted: true))
    }

    func testInstallationIdentifierIsReadWithoutCreatingOne() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("scedra-analytics-\(UUID().uuidString)", isDirectory: true)
        XCTAssertNil(AnalyticsManager.installationIdentifier(in: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let anonymous = root.appendingPathComponent("posthog.anonymousId")
        let payload = try JSONSerialization.data(withJSONObject: ["posthog.anonymousId": "install-id"])
        try payload.write(to: anonymous)
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), "install-id")

        let distinct = root.appendingPathComponent("posthog.distinctId")
        let distinctPayload = try JSONSerialization.data(withJSONObject: ["posthog.distinctId": "distinct-id"])
        try distinctPayload.write(to: distinct)
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), "distinct-id")

        let queue = root.appendingPathComponent("posthog.queueFolder.uuid", isDirectory: true)
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        AnalyticsManager.discardQueuedEvents(at: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.path))
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), "distinct-id")
        try? FileManager.default.removeItem(at: root)
    }

    func testSchedulingErrorsUseCategoriesNotMessages() {
        XCTAssertEqual(AnalyticsManager.schedulingCategory(for: CalendarStoreError.noAccess), "calendar_access")
        XCTAssertEqual(AnalyticsManager.schedulingCategory(for: CalendarStoreError.missingDateOrTime), "missing_time")
        XCTAssertEqual(
            AnalyticsManager.schedulingCategory(for: CalendarStoreError.saveFailed("Event named Dentist at 123 Main")),
            "save_failed"
        )
        let clean = AnalyticsManager.sanitized([
            "error_category": AnalyticsManager.schedulingCategory(
                for: CalendarStoreError.saveFailed("Event named Dentist at 123 Main")
            )
        ])
        XCTAssertEqual(clean["error_category"] as? String, "save_failed")
    }

    func testFirstEventFlagAndReturningLaunchPropertiesStayClosedSet() {
        XCTAssertFalse(AnalyticsManager.hasCreatedFirstEvent)
        AnalyticsManager.defaults.set(true, forKey: AnalyticsManager.firstEventCreatedKey)
        XCTAssertTrue(AnalyticsManager.hasCreatedFirstEvent)

        let props = AnalyticsManager.sanitized([
            "launch_kind": "cold",
            "is_returning": true,
            "is_first": true,
            "step": "home",
            "feature": "calendar_tab",
            "title": "Secret"
        ])
        XCTAssertEqual(props["launch_kind"] as? String, "cold")
        XCTAssertEqual(props["is_returning"] as? Bool, true)
        XCTAssertEqual(props["is_first"] as? Bool, true)
        XCTAssertEqual(props["step"] as? String, "home")
        XCTAssertEqual(props["feature"] as? String, "calendar_tab")
        XCTAssertNil(props["title"])
    }
}

/// Stands in for PostHog so a release-path check never delivers a real event.
/// Offline attempts fail before a byte is accepted. Online attempts are recorded
/// and answered with HTTP 200.
private final class AnalyticsTrafficGate: URLProtocol {
    static let lock = NSLock()
    static var offline = true
    static var attempts: [(url: String, body: String, accepted: Bool)] = []

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host?.lowercased() else { return false }
        return host.contains("posthog.com")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        let body = Self.plaintext(request.httpBody ?? Self.body(from: request))
        Self.lock.lock()
        let accept = !Self.offline
        Self.attempts.append((url, body, accept))
        Self.lock.unlock()
        if !accept {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://us.i.posthog.com")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(from request: URLRequest) -> Data? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 4096)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private static func plaintext(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "" }
        if let text = String(data: data, encoding: .utf8), text.contains("{") { return text }
        guard let inflated = gunzip(data) else { return "" }
        return String(data: inflated, encoding: .utf8) ?? ""
    }
}

private func gunzip(_ data: Data) -> Data? {
    guard !data.isEmpty else { return nil }
    var stream = z_stream()
    var status = inflateInit2_(&stream, MAX_WBITS + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    guard status == Z_OK else { return nil }
    defer { inflateEnd(&stream) }
    var output = Data()
    return data.withUnsafeBytes { raw in
        guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return nil }
        stream.next_in = UnsafeMutablePointer(mutating: base)
        stream.avail_in = uInt(data.count)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 32_768)
        defer { buffer.deallocate() }
        repeat {
            stream.next_out = buffer
            stream.avail_out = 32_768
            status = inflate(&stream, Z_SYNC_FLUSH)
            let produced = 32_768 - Int(stream.avail_out)
            if produced > 0 { output.append(buffer, count: produced) }
        } while status == Z_OK
        return status == Z_STREAM_END ? output : nil
    }
}

/// Uses the real PostHog SDK the release build ships. Requests never leave the process.
final class ScedraAnalyticsReleaseBehaviorTests: XCTestCase {
    private var suiteName = ""
    private var previousDefaults: UserDefaults?

    override func setUp() {
        super.setUp()
        suiteName = "scedra.analytics.release.\(UUID().uuidString)"
        previousDefaults = AnalyticsManager.defaults
        // App host may already have started PostHog from standard defaults; close
        // it so this test can re-setup with the in-process traffic gate.
        AnalyticsManager.resetSDKForTests()
        URLProtocol.registerClass(AnalyticsTrafficGate.self)
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        AnalyticsManager.defaults = suite
        AnalyticsTrafficGate.lock.lock()
        AnalyticsTrafficGate.offline = true
        AnalyticsTrafficGate.attempts = []
        AnalyticsTrafficGate.lock.unlock()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnalyticsTrafficGate.self]
        AnalyticsManager.sessionConfiguration = configuration
    }

    override func tearDown() {
        AnalyticsManager.setEnabled(false)
        AnalyticsManager.resetSDKForTests()
        AnalyticsManager.sessionConfiguration = nil
        URLProtocol.unregisterClass(AnalyticsTrafficGate.self)
        if let previousDefaults {
            AnalyticsManager.defaults = previousDefaults
        }
        UserDefaults().removePersistentDomain(forName: suiteName)
        AnalyticsTrafficGate.lock.lock()
        AnalyticsTrafficGate.offline = true
        AnalyticsTrafficGate.attempts = []
        AnalyticsTrafficGate.lock.unlock()
        super.tearDown()
    }

    func testOptOutKeepsTheSameIDAndDropsAnOfflineEvent() throws {
        let probe = expectation(description: "upload interception")
        let session = URLSession(configuration: try XCTUnwrap(AnalyticsManager.sessionConfiguration))
        let probeURL = URL(string: "https://us.i.posthog.com/batch")!
        var probeRequest = URLRequest(url: probeURL)
        probeRequest.httpMethod = "POST"
        let probeTask = session.uploadTask(with: probeRequest, from: Data("{\"probe\":true}".utf8)) { _, _, _ in
            probe.fulfill()
        }
        probeTask.resume()
        wait(for: [probe], timeout: 5)
        AnalyticsTrafficGate.lock.lock()
        let intercepted = !AnalyticsTrafficGate.attempts.isEmpty
        AnalyticsTrafficGate.lock.unlock()
        XCTAssertTrue(intercepted, "PostHog traffic was not intercepted; refusing to start the SDK")
        guard intercepted else { return }

        AnalyticsManager.setEnabled(true)
        let identifier = try waitForInstallationID()
        let root = storageRoot()

        // The app host may flush app_opened / permission events first. Let that
        // offline flush fail and settle so the next flush is not "Already flushing".
        waitSeconds(2)
        AnalyticsTrafficGate.lock.lock()
        let hostBatches = AnalyticsTrafficGate.attempts
        AnalyticsTrafficGate.attempts = []
        AnalyticsTrafficGate.lock.unlock()
        let hostHadGeoIP = hostBatches.contains {
            $0.url.contains("/batch") && $0.body.contains("\"$geoip_disable\":true")
        }
        let hostHadSession = hostBatches.contains {
            $0.url.contains("/batch") && $0.body.contains("$session_id")
        }

        AnalyticsManager.taskCreated()
        AnalyticsManager.flushForTests()

        let queued = expectation(description: "offline task_created queued")
        let started = Date()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            AnalyticsTrafficGate.lock.lock()
            let sawTaskBatch = AnalyticsTrafficGate.attempts.contains {
                $0.url.contains("/batch") && !$0.accepted && $0.body.contains("task_created")
            }
            AnalyticsTrafficGate.lock.unlock()
            let onDisk = self.queueContains("task_created", under: root)
            if sawTaskBatch || onDisk || Date().timeIntervalSince(started) > 20 {
                timer.invalidate()
                queued.fulfill()
            }
        }
        wait(for: [queued], timeout: 25)
        // One more flush after the first offline failure's backoff window.
        waitSeconds(1.2)
        AnalyticsManager.flushForTests()
        waitSeconds(1.0)

        AnalyticsTrafficGate.lock.lock()
        let snapshot = AnalyticsTrafficGate.attempts
        AnalyticsTrafficGate.lock.unlock()
        let failedTaskBatch = snapshot.contains {
            $0.url.contains("/batch") && !$0.accepted && $0.body.contains("task_created")
        }
        let geoipSeen = hostHadGeoIP || snapshot.contains {
            $0.url.contains("/batch") && $0.body.contains("\"$geoip_disable\":true")
        }
        let sessionSeen = hostHadSession || snapshot.contains {
            $0.url.contains("/batch") && $0.body.contains("$session_id")
        }

        XCTAssertTrue(
            failedTaskBatch || queueContains("task_created", under: root),
            "task_created never reached the offline queue or a failed batch send"
        )
        XCTAssertTrue(geoipSeen, "An outgoing batch must set $geoip_disable")
        XCTAssertTrue(sessionSeen, "An outgoing batch must keep $session_id for PostHog Sessions")
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), identifier)
        XCTAssertTrue(queueContains("task_created", under: root))

        AnalyticsManager.setEnabled(false)
        XCTAssertEqual(AnalyticsManager.existingInstallationIdentifier(), identifier)
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), identifier)
        XCTAssertFalse(queueContains("task_created", under: root))

        // Let the failed send's retry pause expire. Opting back in must not
        // resurrect the discarded offline task_created payload.
        waitSeconds(2)
        AnalyticsTrafficGate.lock.lock()
        AnalyticsTrafficGate.offline = false
        AnalyticsTrafficGate.attempts = []
        AnalyticsTrafficGate.lock.unlock()
        AnalyticsManager.setEnabled(true)
        XCTAssertEqual(AnalyticsManager.existingInstallationIdentifier(), identifier)
        waitSeconds(35)

        AnalyticsTrafficGate.lock.lock()
        let deliveredTask = AnalyticsTrafficGate.attempts.filter {
            $0.accepted && $0.body.contains("task_created")
        }
        AnalyticsTrafficGate.lock.unlock()
        XCTAssertTrue(
            deliveredTask.isEmpty,
            "An event queued offline was sent after opt-out and opt-in: \(deliveredTask.map(\.url))"
        )
        XCTAssertFalse(queueContains("task_created", under: root))
        XCTAssertEqual(AnalyticsManager.existingInstallationIdentifier(), identifier)
        XCTAssertEqual(AnalyticsManager.installationIdentifier(in: root), identifier)
    }

    private func storageRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let bundleID = Bundle.main.bundleIdentifier ?? "com.posthog.unknown"
        return base
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent(AnalyticsManager.projectToken, isDirectory: true)
    }

    private func queueContains(_ needle: String, under root: URL) -> Bool {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return false
        }
        let token = Data(needle.utf8)
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name == "posthog.anonymousId" || name == "posthog.distinctId" { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            if data.range(of: token) != nil { return true }
        }
        return false
    }

    private func waitForInstallationID() throws -> String {
        let found = expectation(description: "installation id")
        var identifier: String?
        let started = Date()
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
            if let id = AnalyticsManager.existingInstallationIdentifier(), !id.isEmpty {
                identifier = id
                timer.invalidate()
                found.fulfill()
            } else if Date().timeIntervalSince(started) > 5 {
                timer.invalidate()
                found.fulfill()
            }
        }
        wait(for: [found], timeout: 6)
        return try XCTUnwrap(identifier)
    }

    private func waitSeconds(_ seconds: TimeInterval) {
        let done = expectation(description: "wait \(seconds)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }
}

/// Sends one real development event when SCEDRA_LIVE_POSTHOG=1. The normal suite skips it.
final class ScedraAnalyticsGeoIpLiveTests: XCTestCase {
    private var suiteName = ""
    private var previousDefaults: UserDefaults?

    override func setUp() {
        super.setUp()
        suiteName = "scedra.analytics.geoip.\(UUID().uuidString)"
        previousDefaults = AnalyticsManager.defaults
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        AnalyticsManager.defaults = suite
        AnalyticsManager.sessionConfiguration = nil
    }

    override func tearDown() {
        AnalyticsManager.setEnabled(false)
        if let previousDefaults {
            AnalyticsManager.defaults = previousDefaults
        }
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testFreshEventIsSentWithGeoIpDisabled() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SCEDRA_LIVE_POSTHOG"] == "1")
        AnalyticsManager.setEnabled(true)
        let started = Date()
        var identifier: String?
        let found = expectation(description: "installation id")
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
            if let id = AnalyticsManager.existingInstallationIdentifier(), !id.isEmpty {
                identifier = id
                timer.invalidate()
                found.fulfill()
            } else if Date().timeIntervalSince(started) > 5 {
                timer.invalidate()
                found.fulfill()
            }
        }
        wait(for: [found], timeout: 6)
        let installationID = try XCTUnwrap(identifier)
        let marker = Int(Date().timeIntervalSince1970)
        AnalyticsManager.aiCompleted(kind: "schedule_parse", durationMs: marker)
        let sent = expectation(description: "leave time for the upload")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { sent.fulfill() }
        wait(for: [sent], timeout: 12)
        print("GEOIP_MARKER \(marker)")
        print("GEOIP_DISTINCT \(installationID)")
    }
}
