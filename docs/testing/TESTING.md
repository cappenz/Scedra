# Testing

How Scedra is tested, what the latest run covered, and where the reports live. Figures below are from the saved Xcode coverage artifacts in this folder.

| Latest run | Value |
|---|---|
| Tests executed | **511** |
| Passed | **502** |
| Failed | **6** (tracked in [KNOWN_ISSUES.md](KNOWN_ISSUES.md)) |
| Skipped | **3** |
| App line coverage (`Scedra.app`) | **56.27%** (15 741 / 27 975) |
| PR | [#3](https://github.com/cappenz/Scedra/pull/3) |

---

## What the suite covers

`ScedraTests` is the XCTest target. It focuses on:

- Turning typed, photo, or voice-style text into appointment drafts
- Drive-time planning and “don’t go home” gap advice
- Placing tasks into free calendar time
- Confirm writes through EventKit on an empty local simulator calendar
- Keeping analytics payloads on a closed property allowlist

Runs use an isolated simulator. Live PostHog stays off (`SCEDRA_LIVE_POSTHOG` unset). No personal calendar accounts.

Full write-up: [SUMMARY.md](SUMMARY.md) · [run-metadata.txt](run-metadata.txt)

---

## Testing styles (with examples)

### Black-box

Feed free text in; assert the draft the user would see. No peeking at parser internals.

[ScedraLogicTests.swift](../../ScedraTests/ScedraLogicTests.swift) — `testTypePathParsesTodayTimeAndAssumesOneHour`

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

### White-box

Exercise a specific helper and its edge rules (Maps seconds → drive minutes).

[ScedraLogicTests.swift](../../ScedraTests/ScedraLogicTests.swift) — `testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty`

```swift
func testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty() {
    XCTAssertEqual(TravelEstimator.minutesFromExpectedTravelTime(12 * 60), 12)
    XCTAssertNil(TravelEstimator.minutesFromExpectedTravelTime(0), "no route is not a guess")
    XCTAssertEqual(TravelEstimator.minutesFromExpectedTravelTime(3600), 60)
    XCTAssertNil(TravelEstimator.minutesFromExpectedTravelTime(10 * 3600))
}
```

### Adversarial

Hostile inputs that look like times (suite numbers, room ranges, ages) must not steal the clock.

[ScedraPhotoTimeTests.swift](../../ScedraTests/ScedraPhotoTimeTests.swift) — `testSuiteRoomAndAgeNumbersNeverBecomeTheTime`

```swift
func testSuiteRoomAndAgeNumbersNeverBecomeTheTime() throws {
    let suite = try only(photoDrafts([
        "Dentist Oct 14 at 10:30 AM", "500 Elm St Suite 14", "Palo Alto"
    ]))
    assertClock(suite.start, hour: 10, minute: 30)

    let room = try only(photoDrafts(["Dentist Oct 14 at 10 AM", "Room 13-15"]))
    assertClock(room.start, hour: 10, minute: 0)
}
```

Privacy-oriented adversarial checks live in [ScedraAnalyticsTests.swift](../../ScedraTests/ScedraAnalyticsTests.swift) (`testCapturePropertiesStayOnTheAllowlist`).

### Unit

Pure functions, no I/O. The travel-minutes test above is also a unit test.

### Subsystem

Related helpers together—here, home-gap advice with stubbed drive minutes (no live Maps).

[ScedraHomeGapTests.swift](../../ScedraTests/ScedraHomeGapTests.swift) — `testTightGapDoesNotFitHomeDetour`

```swift
func testTightGapDoesNotFitHomeDetour() throws {
    let dentist = stop("a", "Dentist", start: time(14), end: time(15))
    let riding = stop("b", "Riding", start: time(15, 40), end: time(16, 40), place: "barn")
    let suggestion = try XCTUnwrap(
        advice(first: dentist, second: riding, aToHome: 20, homeToB: 20, aToB: 10, buffer: 5)
    )
    XCTAssertEqual(suggestion.kind, .stayOut)
    XCTAssertEqual(suggestion.headline, "Don’t go home — go to Riding")
}
```

### Integration

Real `CalendarStore` + EventKit on the simulator’s empty local calendar; Maps stubbed. Asserts the day after Confirm.

[ScedraDriveChainStoreTests.swift](../../ScedraTests/ScedraDriveChainStoreTests.swift) — `testConfirmSaveUsesDayChainAndDeletesOldSchemeSiblings`

```swift
try await store.save(draft(title: "target", …), travel: travel(start: targetStart))
try await store.save(draft(title: "Heart", …), travel: travel(start: heartStart))
let titles = timedEvents().map { $0.title ?? "" }
XCTAssertEqual(titles, [
    ScedraString("Drive to target"),
    "target",
    ScedraString("Drive to Heart from target"),
    "Heart",
    ScedraString("Drive home"),
])
```

---

## Baseline vs latest

| Metric | Baseline | Latest |
|---|---|---|
| Tests executed | 477 | **511** (+34) |
| Passed | 467 | **502** |
| Failed | 7 | **6** |
| Skipped | 3 | **3** |
| Pass rate | ~97.9% | ~98.2% |
| `Scedra.app` coverage | **45.19%** (12 641 / 27 975) | **56.27%** (15 741 / 27 975) |

That’s **+11.08 pp** and **+3 100** covered executable lines, from domain/EventKit/hosting/privacy tests with real assertions—not filler to pad the percentage.

---

## Core subsystem coverage

From [coverage-scedra-app-by-file.txt](coverage-scedra-app-by-file.txt):

| Area | Files | Coverage |
|---|---|---|
| Appointment parsing | `EventExtractor.swift` | **94.51%** |
| Calendar card / OCR | `CalendarCardParser.swift` | **87.30%** |
| Drive-time planning | `DriveChainLogic.swift`, `DriveTimeLogic.swift` | **96.36%**, **94.90%** |
| Home-gap logic | `HomeGapLogic.swift` | **94.11%** |
| Travel helpers | `TravelEstimator.swift` | **61.22%** (math is high; live Maps stays low) |
| Tasks | `TaskAvailability.swift`, `TaskStore.swift`, `TaskAutoScheduler.swift` | **98.43%**, **87.27%**, **93.33%** |
| Analytics privacy | `AnalyticsManager.swift` | **96.66%** |
| Place scoring | `PlaceSearch.swift` | **83.89%** |

Overall app: **56.27%**.

---

## Why coverage is uneven

- **SwiftUI surfaces** (`ReviewView` 1.36%, `CalendarTabView` 4.64%) are mostly layout. The suite hits the logic those screens call, not every view body line.
- **Live Apple frameworks** (MapKit, geocoding, speech, Vision, notification routers like `HomeGapRouter` at 0%) are stubbed at seams; tests check decisions given known inputs.
- **DEBUG demos** are out of product paths and stay at 0%.

Chasing higher % there would need production test hooks or heavy UI/device runs. Preference: cover scheduling, parsing, drive time, tasks, and privacy well.

---

## Known failing tests

Six failures remain on purpose—they document real product or localization bugs and were not skipped or softened. See [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

1. Zero-gap drive replan can drop a good A→B block when Maps is only partly done.
2. Named-town place pick can lose to a closer wrong city.
3. Common Maps picker fixtures (stadium / lunch / Delivery / parking) still misfire.
4. Portal OCR Review transcript stays glued.
5. iMessage OCR Review transcript misses readable “Daily”.
6. Some chrome strings lack `en` / `fr` / `es` / `de` in the string catalog.

Fixes belong in app or catalog changes; this branch’s testing work is **tests + docs only**.

---

## Scope of the testing branch

Commits for this work touch:

- `ScedraTests/**`
- `docs/testing/**`
- `README.md` / root `TESTING.md` pointers

They do not change shipping app behavior, UI, settings, or dependencies.

---

## Related links

| | |
|---|---|
| Pull request | https://github.com/cappenz/Scedra/pull/3 |
| This page | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/TESTING.md |
| Full run notes | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/SUMMARY.md |
| Known issues | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/KNOWN_ISSUES.md |
| Coverage folder | https://github.com/cappenz/Scedra/tree/cursor/privacy-policy/docs/testing |
| Full `xccov` report | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-full.txt |
| Per-file app coverage | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-scedra-app-by-file.txt |
