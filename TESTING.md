# Scedra testing (assignment submission)

This is the single entry document for the testing assignment. All numbers below come from the completed isolated-simulator run documented in [`docs/testing/SUMMARY.md`](docs/testing/SUMMARY.md). **No further suite runs or production fixes were required for this submission.**

| Final result | Value |
|---|---|
| Tests executed | **511** |
| Passed | **502** |
| Failed (unique cases) | **6** (known issues; left failing on purpose) |
| Skipped | **3** |
| Production coverage (`Scedra.app`) | **56.27%** (15 741 / 27 975 lines) |
| Pull request | [cappenz/Scedra#3](https://github.com/cappenz/Scedra/pull/3) |

Constraints honored for the testing workstream: test files + testing documentation only; isolated simulator; `SCEDRA_LIVE_POSTHOG` unset; no personal calendar data; no live analytics.

---

## Six required testing categories

Each category has a **passing** example from the final run. Code is abbreviated for readability; full tests are linked.

### 1. Black-box

**Why it qualifies:** Input is free text only. The assertion checks the observable draft (date/time flags, assumed duration, location string) without inspecting parser internals.

**File:** [`ScedraTests/ScedraLogicTests.swift`](ScedraTests/ScedraLogicTests.swift) — `testTypePathParsesTodayTimeAndAssumesOneHour`

```swift
func testTypePathParsesTodayTimeAndAssumesOneHour() {
    let drafts = EventExtractor.drafts(from: "dentist today at 2 at McDonald's")
    XCTAssertEqual(drafts.count, 1)
    let draft = drafts[0]
    XCTAssertTrue(draft.hasDate)
    XCTAssertTrue(draft.hasTime)
    XCTAssertTrue(draft.durationAssumed)
    XCTAssertEqual(draft.durationMinutes, 60)
    XCTAssertTrue(draft.location.localizedCaseInsensitiveContains("McDonald"))
}
```

### 2. White-box

**Why it qualifies:** Calls a pure conversion helper and asserts the internal clamp rules (including that `0` / garbage / 10-hour Maps results do not become a guessed 60 minutes).

**File:** [`ScedraTests/ScedraLogicTests.swift`](ScedraTests/ScedraLogicTests.swift) — `testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty`

```swift
func testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty() {
    XCTAssertEqual(TravelEstimator.minutesFromExpectedTravelTime(12 * 60), 12)
    XCTAssertNil(TravelEstimator.minutesFromExpectedTravelTime(0), "no route is not a guess")
    XCTAssertEqual(
        TravelEstimator.minutesFromExpectedTravelTime(3600),
        60,
        "60 is allowed only when Apple Maps actually returned 3600 seconds"
    )
    XCTAssertNil(
        TravelEstimator.minutesFromExpectedTravelTime(10 * 3600),
        "a 10-hour Maps result is a wrong pin, not a Drive to overlay"
    )
}
```

### 3. Adversarial

**Why it qualifies:** Hostile OCR-like strings (`Suite 14`, `Room 13-15`, age ranges) try to become the appointment clock; the test requires the real clock (`10:30` / `10:00`) to win.

**File:** [`ScedraTests/ScedraPhotoTimeTests.swift`](ScedraTests/ScedraPhotoTimeTests.swift) — `testSuiteRoomAndAgeNumbersNeverBecomeTheTime`

```swift
func testSuiteRoomAndAgeNumbersNeverBecomeTheTime() throws {
    let suite = try only(photoDrafts(["Dentist Oct 14 at 10:30 AM", "500 Elm St Suite 14", "Palo Alto"]))
    assertClock(suite.start, hour: 10, minute: 30)

    let room = try only(photoDrafts(["Dentist Oct 14 at 10 AM", "Room 13-15"]))
    assertClock(room.start, hour: 10, minute: 0)

    let ages = try only(photoDrafts(["Kids 14-16 soccer Oct 14 at 10:00 AM"]))
    assertClock(ages.start, hour: 10, minute: 0)
}
```

**Privacy adversarial (extra):** [`ScedraTests/ScedraAnalyticsTests.swift`](ScedraTests/ScedraAnalyticsTests.swift) — `testCapturePropertiesStayOnTheAllowlist` smuggles `query` / `latitude` / `title` / `transcript` through `AnalyticsManager.sanitized` and asserts they are dropped.

### 4. Unit

**Why it qualifies:** Same travel-minutes helper as the white-box example: no I/O, no EventKit, fixed inputs and outputs. (A single test can satisfy more than one category.)

**File:** [`ScedraTests/ScedraLogicTests.swift`](ScedraTests/ScedraLogicTests.swift) — `testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty` (see White-box above)

### 5. Subsystem

**Why it qualifies:** Exercises `HomeGapLogic` end-to-end for a Don’t-go-home decision with **fake drive minutes only** (no MapKit). Asserts kind, headlines, and detail copy for a 40-minute gap that cannot fit a home detour.

**File:** [`ScedraTests/ScedraHomeGapTests.swift`](ScedraTests/ScedraHomeGapTests.swift) — `testTightGapDoesNotFitHomeDetour`

```swift
func testTightGapDoesNotFitHomeDetour() throws {
    // Leave dentist at 3:00. Home path needs 20+20+5 = 45. B is at 3:40. 40 min gap.
    let dentist = stop("a", "Dentist", start: time(14), end: time(15))
    let riding = stop("b", "Riding", start: time(15, 40), end: time(16, 40), place: "barn")
    let suggestion = try XCTUnwrap(
        advice(first: dentist, second: riding, aToHome: 20, homeToB: 20, aToB: 10, buffer: 5)
    )
    XCTAssertEqual(suggestion.kind, .stayOut)
    XCTAssertEqual(suggestion.headline, "Don’t go home — go to Riding")
    XCTAssertTrue(suggestion.detail.contains("~10 min drive"), suggestion.detail)
}
```

### 6. Integration

**Why it qualifies:** Real `CalendarStore` + EventKit Confirm saves on the **empty local** simulator calendar (Maps stubbed via `CalendarTravelBackfill.estimateProvider`). Asserts the day titles and drive-block times after two saves, including deletion of stale siblings.

**File:** [`ScedraTests/ScedraDriveChainStoreTests.swift`](ScedraTests/ScedraDriveChainStoreTests.swift) — `testConfirmSaveUsesDayChainAndDeletesOldSchemeSiblings`

```swift
func testConfirmSaveUsesDayChainAndDeletesOldSchemeSiblings() async throws {
    // …insert stale Drive siblings, then:
    try await store.save(draft(title: "target", start: targetStart, minutes: 60, place: "Target"),
                         travel: travel(start: targetStart))
    try await store.save(draft(title: "Heart", start: heartStart, minutes: 60, place: "H Mart"),
                         travel: travel(start: heartStart))

    let titles = timedEvents().map { $0.title ?? "" }
    XCTAssertEqual(titles, [
        ScedraString("Drive to target"),
        "target",
        ScedraString("Drive to Heart from target"),
        "Heart",
        ScedraString("Drive home"),
    ])
    XCTAssertFalse(titles.contains("Drive to H Mart"))
}
```

---

## Final test results

| Metric | Final run |
|---|---|
| Executed | **511** |
| Passed | **502** |
| Failed (unique) | **6** |
| Assertion failures (XCTest) | **9** (picker fixture contributes 4) |
| Skipped | **3** |
| Suite wall time | ~63.5 s (plus ~600 s simulator-diagnostics timeout after tests) |
| Result | `** TEST FAILED **` (expected: six known issues only) |

Skipped on purpose: `ScedraMapProbe` (2, manual) and `ScedraAnalyticsGeoIpLiveTests` (1, needs `SCEDRA_LIVE_POSTHOG=1`).

Raw log scraps: [`docs/testing/xcodebuild-summary.txt`](docs/testing/xcodebuild-summary.txt), [`docs/testing/failures-and-skips-raw.txt`](docs/testing/failures-and-skips-raw.txt), [`docs/testing/run-metadata.txt`](docs/testing/run-metadata.txt).

---

## Before-and-after coverage

| Metric | Baseline | After |
|---|---|---|
| Tests executed | 477 | **511** (+34) |
| Passed | 467 | **502** |
| Failed (unique) | 7 | **6** |
| Skipped | 3 | **3** |
| `Scedra.app` line coverage | **45.19%** (12 641 / 27 975) | **56.27%** (15 741 / 27 975) |
| Covered lines delta | — | **+3 100** |
| Coverage delta | — | **+11.08** percentage points |
| `ScedraTests.xctest` coverage | 93.50% | 93.83% |

Target band was **55–60%** application coverage (60% stretch). Achieved **56.27%** with meaningful assertions only. Stretch 60% was not forced with empty smoke tests.

### Coverage report links (in repo)

| Report | Path |
|---|---|
| Full human-readable | [`docs/testing/coverage-full.txt`](docs/testing/coverage-full.txt) |
| Full JSON | [`docs/testing/coverage-full.json`](docs/testing/coverage-full.json) |
| Production-focused JSON | [`docs/testing/coverage-production.json`](docs/testing/coverage-production.json) |
| App files (text) | [`docs/testing/coverage-scedra-app-by-file.txt`](docs/testing/coverage-scedra-app-by-file.txt) |
| App files (CSV) | [`docs/testing/coverage-scedra-app-files.csv`](docs/testing/coverage-scedra-app-files.csv) |
| App files (raw xccov) | [`docs/testing/coverage-scedra-app-files.txt`](docs/testing/coverage-scedra-app-files.txt) |
| Test-target files | [`docs/testing/coverage-scedra-tests-files.txt`](docs/testing/coverage-scedra-tests-files.txt) |
| Narrative summary | [`docs/testing/SUMMARY.md`](docs/testing/SUMMARY.md) |
| Coverage plan | [`docs/testing/COVERAGE-PLAN.md`](docs/testing/COVERAGE-PLAN.md) |

---

## Six remaining known failures

These are **genuine** application, display, or localization bugs. They were **not** disabled, skipped, deleted, or weakened. Full table: [`docs/testing/KNOWN_ISSUES.md`](docs/testing/KNOWN_ISSUES.md). Investigation: [`docs/testing/FAILURE-INVESTIGATION.md`](docs/testing/FAILURE-INVESTIGATION.md).

| Severity | Test | User impact (short) |
|---|---|---|
| High | `testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling` | Partial Maps results can delete the last good A→B drive on back-to-back appointments. |
| High | `testNamedTownBeatsACloserWrongCity` | Named town (e.g. Menlo Park) can lose to a closer wrong-city pin. |
| High | `testPickerCasesSeenInLiveAppleMapsResults` | Wrong auto-pin / chooser for stadium, lunch, Delivery, parking-lot shapes. |
| Medium | `testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle` | Portal OCR Review transcript stays glued (hard to read). |
| Medium | `testGluedIMessageRecognizedLinesBecomeReadableTranscript` | Chat OCR Review transcript misses readable “Daily”. |
| Medium | `testStringCatalogCoversPhoneLanguages` | 28 chrome strings missing `en/fr/es/de` in `Localizable.xcstrings`. |

One earlier failure (`connectingDriveWindow` / `hopAfter`) was an **outdated test expectation**; it was corrected in tests only and is no longer failing.

---

## Production code unchanged (testing workstream)

The testing commit on this branch (`a775b2a`) contains **only**:

- `ScedraTests/**`
- `docs/testing/**`

No production `Scedra/**` Swift, UI, translations, settings, entitlements, dependencies, or shared scheme changes are part of that commit. (Earlier privacy-policy documentation commits may also appear on the same PR branch; they are separate from this testing deliverable.)

---

## Teacher links (GitHub)

Use the PR branch `cursor/privacy-policy` (or PR #3):

| What | Link |
|---|---|
| Pull request | https://github.com/cappenz/Scedra/pull/3 |
| This document (`TESTING.md`) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/TESTING.md |
| README (stats + links) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/README.md |
| Results & coverage narrative | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/SUMMARY.md |
| Known failures | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/KNOWN_ISSUES.md |
| Failure investigation | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/FAILURE-INVESTIGATION.md |
| Coverage plan | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/COVERAGE-PLAN.md |
| Full coverage report | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-full.txt |
| App coverage by file | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-scedra-app-by-file.txt |
| App coverage CSV | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-scedra-app-files.csv |
| Production coverage JSON | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-production.json |
| Testing folder | https://github.com/cappenz/Scedra/tree/cursor/privacy-policy/docs/testing |
| Black-box / white-box / unit examples | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraLogicTests.swift |
| Adversarial (OCR) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraPhotoTimeTests.swift |
| Adversarial (privacy) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraAnalyticsTests.swift |
| Subsystem | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraHomeGapTests.swift |
| Integration | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraDriveChainStoreTests.swift |
| Coverage batch tests | https://github.com/cappenz/Scedra/tree/cursor/privacy-policy/ScedraTests |
