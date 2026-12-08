# Scedra testing summary

School assignment summary based on the completed test run. Numbers come from the saved coverage reports in this folder—not estimates.

| Final result | Value |
|---|---|
| Tests run | **511** |
| Passed | **502** |
| Failed | **6** (known issues, left failing on purpose) |
| Skipped | **3** |
| App coverage (`Scedra.app`) | **56.27%** (15 741 of 27 975 lines) |
| Pull request | [cappenz/Scedra#3](https://github.com/cappenz/Scedra/pull/3) |

---

## Overview

Scedra’s test suite is an Xcode XCTest target (`ScedraTests`). It checks how the app:

- turns voice, photo, or typed text into appointment drafts
- plans drive times and “don’t go home” gaps
- places tasks in free time
- writes to Apple Calendar on an **empty local** simulator calendar
- keeps analytics properties on a privacy allowlist

Tests ran on an isolated iPhone simulator. Live PostHog analytics stayed off (`SCEDRA_LIVE_POSTHOG` unset). No personal calendar accounts were used.

More detail: [SUMMARY.md](SUMMARY.md) · [run-metadata.txt](run-metadata.txt)

---

## Six required testing categories

Each example below **passed** in the final run.

### 1. Black-box

Give the system only an input and check the output—without looking at how parsing works inside.

**File:** [ScedraLogicTests.swift](../../ScedraTests/ScedraLogicTests.swift) — `testTypePathParsesTodayTimeAndAssumesOneHour`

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

Call a specific helper and check its internal rules (here: converting Apple Maps seconds into drive minutes).

**File:** [ScedraLogicTests.swift](../../ScedraTests/ScedraLogicTests.swift) — `testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty`

```swift
func testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty() {
    XCTAssertEqual(TravelEstimator.minutesFromExpectedTravelTime(12 * 60), 12)
    XCTAssertNil(TravelEstimator.minutesFromExpectedTravelTime(0), "no route is not a guess")
    XCTAssertEqual(TravelEstimator.minutesFromExpectedTravelTime(3600), 60)
    XCTAssertNil(TravelEstimator.minutesFromExpectedTravelTime(10 * 3600))
}
```

### 3. Adversarial

Try to trick the parser with numbers that look like times but are not (suite, room, age ranges).

**File:** [ScedraPhotoTimeTests.swift](../../ScedraTests/ScedraPhotoTimeTests.swift) — `testSuiteRoomAndAgeNumbersNeverBecomeTheTime`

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

### 4. Unit

A small, pure check with no calendar, maps, or UI. The travel-minutes test above also counts as a unit test.

**File:** [ScedraLogicTests.swift](../../ScedraTests/ScedraLogicTests.swift) — same `testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty`

### 5. Subsystem

Several related helpers work together (home-gap advice) using **fake** drive minutes—no live Maps.

**File:** [ScedraHomeGapTests.swift](../../ScedraTests/ScedraHomeGapTests.swift) — `testTightGapDoesNotFitHomeDetour`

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

### 6. Integration

Real CalendarStore + EventKit on the simulator’s empty local calendar (Maps stubbed). Checks the day after Confirm saves.

**File:** [ScedraDriveChainStoreTests.swift](../../ScedraTests/ScedraDriveChainStoreTests.swift) — `testConfirmSaveUsesDayChainAndDeletesOldSchemeSiblings`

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

## Before and after

| Metric | Before | After |
|---|---|---|
| Tests run | 477 | **511** (+34) |
| Passed | 467 | **502** |
| Failed | 7 | **6** |
| Skipped | 3 | **3** |
| Pass rate (of executed) | 467 / 477 ≈ 97.9% | 502 / 511 ≈ 98.2% |
| App coverage | **45.19%** (12 641 / 27 975) | **56.27%** (15 741 / 27 975) |

Coverage rose by **11.08 percentage points** and **3 100** more executable lines were covered. That came from new meaningful tests (domain logic, calendar, hosting smoke, privacy), not empty tests written only to raise the percentage.

---

## Coverage of core subsystems

From [coverage-scedra-app-by-file.txt](coverage-scedra-app-by-file.txt):

| Area | Main files | Coverage |
|---|---|---|
| Appointment parsing | `EventExtractor.swift` | **94.51%** |
| Calendar card / OCR parsing | `CalendarCardParser.swift` | **87.30%** |
| Drive-time scheduling | `DriveChainLogic.swift`, `DriveTimeLogic.swift` | **96.36%**, **94.90%** |
| Home-gap (“don’t go home”) | `HomeGapLogic.swift` | **94.11%** |
| Travel math helpers | `TravelEstimator.swift` | **61.22%** (pure helpers are high; live Maps paths stay low) |
| Task placement | `TaskAvailability.swift`, `TaskStore.swift`, `TaskAutoScheduler.swift` | **98.43%**, **87.27%**, **93.33%** |
| Privacy / analytics guards | `AnalyticsManager.swift` | **96.66%** |
| Place search scoring | `PlaceSearch.swift` | **83.89%** |

Overall app: **56.27%**.

---

## Why some areas have lower coverage

- **Large SwiftUI screens** (`ReviewView.swift` 1.36%, `CalendarTabView.swift` 4.64%) are mostly layout and navigation. Unit tests target the logic next to those screens, not every button and animation.
- **Live Apple services** (MapKit directions, geocoding, speech, Vision, notifications routers such as `HomeGapRouter.swift` at 0%) need the network or device hardware. The suite stubs those seams and tests the decisions that use the results instead of calling Apple live in every test.
- **DEBUG demos** are not product paths and stay at 0%.

Raising those areas a lot would need production changes for test hooks, or slow UI/device tests. For this assignment we prioritized solid coverage of scheduling, parsing, drive time, tasks, and privacy.

---

## Six remaining failures (left on purpose)

These still fail because they show **real app or localization bugs**. They were not skipped or weakened. Details: [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

1. **Zero-gap drive replan** — a partial Maps result can remove a good A→B drive block.
2. **Named town vs closer wrong city** — place picker can miss the named town.
3. **Live Maps picker fixtures** — stadium / lunch / Delivery / parking cases pick wrong.
4. **Portal OCR transcript** — Review text stays glued together.
5. **iMessage OCR transcript** — readable “Daily” is missing in the Review transcript.
6. **String catalog** — some UI strings lack English/French/Spanish/German entries.

Fixing them would mean changing production code or translations. This testing workstream only changed **tests and docs**.

---

## Meaningful tests over max coverage

The goal band was about **55–60%** app coverage. We reached **56.27%**. Pushing toward a higher number with tests that assert almost nothing would inflate the metric without proving the app works. New tests focus on core behavior, edge cases, privacy, and errors.

---

## Production code unchanged

The testing commits on this branch add or edit only:

- `ScedraTests/**`
- `docs/testing/**`
- root `TESTING.md` / `README.md` links

They do **not** change production app features, UI, or behavior.

---

## Links for submission

| Item | Link |
|---|---|
| Pull request | https://github.com/cappenz/Scedra/pull/3 |
| This summary | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/TESTING.md |
| README | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/README.md |
| Full run write-up | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/SUMMARY.md |
| Known failures | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/KNOWN_ISSUES.md |
| Coverage reports folder | https://github.com/cappenz/Scedra/tree/cursor/privacy-policy/docs/testing |
| Full coverage report | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-full.txt |
| Coverage by file | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-scedra-app-by-file.txt |
| Coverage CSV | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/docs/testing/coverage-scedra-app-files.csv |
| Logic / unit / black-box tests | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraLogicTests.swift |
| Adversarial OCR tests | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraPhotoTimeTests.swift |
| Subsystem (home gap) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraHomeGapTests.swift |
| Integration (EventKit) | https://github.com/cappenz/Scedra/blob/cursor/privacy-policy/ScedraTests/ScedraDriveChainStoreTests.swift |
