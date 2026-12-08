# Scedra testing and coverage report

Generated from a real `xcodebuild test` run on an isolated iOS Simulator after **test-only** corrections and coverage batches. No production application source, UI, translations, settings, entitlements, dependencies, or the shared Xcode scheme were modified for this work. `SCEDRA_LIVE_POSTHOG` was unset. No personal calendar data and no live analytics.

## Before / after (vs original baseline)

| Metric | Baseline | After |
|---|---|---|
| Tests executed | **477** | **511** (+34) |
| Passed | **467** | **502** (+35) |
| Failed (unique test cases) | **7** | **6** (−1 outdated hopAfter expectation) |
| Assertion failures (XCTest) | **11** | **9** |
| Skipped | **3** | **3** |
| Production coverage (`Scedra.app`) | **45.19%** (12 641 / 27 975) | **56.27%** (15 741 / 27 975) |
| Covered executable lines delta | — | **+3 100** lines |
| Coverage delta | — | **+11.08** percentage points |
| Test-target coverage (`ScedraTests.xctest`) | **93.50%** (15 147 / 16 200) | **93.83%** (16 610 / 17 703) |
| Result | `** TEST FAILED **` | `** TEST FAILED **` (expected: six known issues) |

Target band was **55–60%** overall `Scedra.app` coverage (60% stretch). Achieved **56.27%** with meaningful assertions only—no empty smoke padding. Further gains toward 60%+ without production seams are mostly blocked by large SwiftUI bodies and live MapKit/Vision/speech paths (see [`COVERAGE-PLAN.md`](COVERAGE-PLAN.md)).

## Headline numbers (latest run)

| Metric | Value |
|---|---|
| Tests executed | **511** |
| Passed | **502** |
| Failed (unique test cases) | **6** |
| Assertion failures reported by XCTest | **9** |
| Skipped | **3** |
| New coverage / batch tests added | **34** (`ScedraCoverage*.swift`) |
| Test execution time | **63.461 s** (63.569 s wall for the suite) |
| Full `xcodebuild` observer elapsed | **682.538 s** (includes a ~600 s simulator-diagnostics timeout after tests finished) |
| Production coverage (`Scedra.app`) | **56.27%** (15 741 / 27 975 lines) |
| Test-target coverage (`ScedraTests.xctest`) | **93.83%** (16 610 / 17 703 lines) |
| Result | `** TEST FAILED **` |

Pass/fail/skip counts above are unique XCTest cases. XCTest’s “9 failures” counts individual assertion failures inside those 6 cases (`testPickerCasesSeenInLiveAppleMapsResults` contributes 4).

## What changed (tests + docs only)

1. **Corrected** `ScedraDriveTimeTests.testConnectingDriveWindowEqualCutMath` for the intentional `connectingDriveWindow` (straddle-only) / `hopAfter` (fit-in-gap) API split. Meaningful straddle assertions preserved; the outdated “fit → connectingDriveWindow” expectation now asserts `nil` + `hopAfter`.
2. **Documented** the six remaining genuine failures in [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) (severity, user impact, recommended production/catalog fixes). Tests were **not** skipped, deleted, or weakened.
3. **Added** domain / EventKit / UIHosting coverage batches in `ScedraTests/ScedraCoverage*.swift` per [`COVERAGE-PLAN.md`](COVERAGE-PLAN.md).

## Environment

- Xcode 27.0 (Build 27A266a)
- Simulator: **Scedra Coverage Isolated** (`8DEC962F-33B2-43BB-9DC0-42670B8E48A7`)
- Device type: iPhone 17 / iOS 27.0
- No personal calendar account on the simulator
- Calendar and When-In-Use location granted with `simctl privacy` against the empty local calendar only
- Command (coverage via CLI flag only; scheme unchanged):

```bash
unset SCEDRA_LIVE_POSTHOG
xcodebuild test \
  -project Scedra.xcodeproj \
  -scheme Scedra \
  -destination 'platform=iOS Simulator,id=8DEC962F-33B2-43BB-9DC0-42670B8E48A7' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/scedra-coverage2/TestResults.xcresult \
  -derivedDataPath /tmp/scedra-coverage2/DerivedData
```

Raw artifacts also live under `/tmp/scedra-coverage2/` on this machine.

## Assignment categories (all represented by passing tests)

A single test may count for more than one category. Every category below has at least one **passing** example from this run.

| Category | Passing example | Why it fits |
|---|---|---|
| **Black-box** | `ScedraLogicTests.testTypePathParsesTodayTimeAndAssumesOneHour` | Feeds free text into `EventExtractor.drafts(from:)` and asserts the observable draft (date/time flags, 60-minute assumed duration, McDonald location) without inspecting parser internals. |
| **White-box** | `ScedraLogicTests.testAppleMapsSecondsBecomeDriveMinutesAndNeverDefaultToSixty` | Calls `TravelEstimator.minutesFromExpectedTravelTime` and asserts the internal 1…240 minute clamp. |
| **Adversarial** | `ScedraPhotoTimeTests.testSuiteRoomAndAgeNumbersNeverBecomeTheTime` | Hostile OCR-like strings must not become the appointment clock. |
| **Adversarial** (privacy) | `ScedraCoverageAnalyticsSurfaceTests` / `ScedraAnalyticsTests` sanitizer cases | Tries to smuggle free text / unknown error categories / private keys; closed-set tokenization and allowlist drop them. |
| **Unit** | Same white-box travel-minutes test | Pure function, no I/O, fixed inputs/outputs. |
| **Subsystem** | `ScedraCoverageDriveLeaveTests` / `ScedraHomeGapTests` | Drive/leave/home-gap pure helpers with stubs only. |
| **Integration** | `ScedraCoverageCalendarStoreTests` / `ScedraDriveChainStoreTests` | Real `CalendarStore` + `EKEventStore` on the empty local calendar (or memory writers). |
| **Integration** (UIHosting) | `ScedraCoverageHostingTests` | `UIHostingController` smoke for key SwiftUI surfaces without changing production UI. |

## Tests that need network or calendar access

| Test / suite | Requirement | This run |
|---|---|---|
| `ScedraPlaceNetworkTests` (3 tests) | Live MapKit / geocoder; skips with `XCTSkip` if unavailable | **Passed** (network available) |
| `ScedraDriveChainStoreTests` / coverage calendar tests | Full EventKit calendar access; skips if `store.access != .full` | **Passed** (local calendar permission; no personal account) |
| `ScedraMapProbe` (2 tests) | Manual MapKit probe; always skipped in `setUp` | **Skipped** (by design) |
| `ScedraAnalyticsGeoIpLiveTests.testFreshEventIsSentWithGeoIpDisabled` | Live PostHog; requires `SCEDRA_LIVE_POSTHOG=1` | **Skipped** (`SCEDRA_LIVE_POSTHOG` unset) |
| `ScedraAnalyticsReleaseBehaviorTests.testOptOutKeepsTheSameIDAndDropsAnOfflineEvent` | In-process `URLProtocol` gate; does **not** need the public network | **Passed** |

## Failures left unchanged (known issues)

Six unique test cases still fail. They are genuine application, display, or localization problems. Full write-up: [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md). Investigation detail: [`FAILURE-INVESTIGATION.md`](FAILURE-INVESTIGATION.md).

| Severity | Test |
|---|---|
| High | `ScedraDriveTimeTests.testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling` |
| High | `ScedraPlaceTests.testNamedTownBeatsACloserWrongCity` |
| High | `ScedraPlaceTests.testPickerCasesSeenInLiveAppleMapsResults` (4 assertions) |
| Medium | `ScedraCaptureTests.testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle` |
| Medium | `ScedraCaptureTests.testGluedIMessageRecognizedLinesBecomeReadableTranscript` |
| Medium | `ScedraLogicTests.testStringCatalogCoversPhoneLanguages` |

The outdated `connectingDriveWindow` / `hopAfter` failure was **corrected in tests only** and is no longer failing.

## Coverage reports (this folder)

| File | Contents |
|---|---|
| [coverage-full.txt](coverage-full.txt) | Full human-readable `xccov` report (all targets, functions) |
| [coverage-full.json](coverage-full.json) | Full JSON `xccov` report |
| [coverage-production.json](coverage-production.json) | Production-focused JSON: `Scedra.app` per-file + test-target totals |
| [coverage-scedra-app-by-file.txt](coverage-scedra-app-by-file.txt) | Human-readable **Scedra.app** Swift file coverage only |
| [coverage-scedra-app-files.csv](coverage-scedra-app-files.csv) | Same as CSV |
| [coverage-scedra-app-files.txt](coverage-scedra-app-files.txt) | Raw `xccov --files-for-target Scedra.app` |
| [coverage-scedra-tests-files.txt](coverage-scedra-tests-files.txt) | Raw listing for `ScedraTests.xctest` |
| [run-metadata.txt](run-metadata.txt) | Simulator, env, before/after counters |
| [KNOWN_ISSUES.md](KNOWN_ISSUES.md) | Six remaining failures: severity, impact, recommended fixes |
| [COVERAGE-PLAN.md](COVERAGE-PLAN.md) | Domain batches and realism notes for 55–60% |
| [FAILURE-INVESTIGATION.md](FAILURE-INVESTIGATION.md) | Root-cause notes for each failure |

### Coverage reading notes

- **Production (`Scedra.app`)**: **56.27%** line coverage — the number that matters for app coverage.
- **Test target (`ScedraTests.xctest`)**: **93.83%**. Separated so it does not inflate app coverage.
- **Dependencies (PostHog SPM, etc.)**: Do not treat dependency coverage as app coverage.

### High / low coverage files (production, latest)

Highest among domain logic (examples): `DayTimelineLayout.swift` 98.86%, `TaskAvailability.swift` 98.43%, `PlaceMemory.swift` 97.73%, `EventExtractor.swift` 94.51%.

Lowest / UI-heavy (examples): DEBUG demos, `OnboardingChecklistView.swift`, `HomeGapRouter.swift` at **0%**; `ReviewView.swift` 1.36%; `CalendarTabView.swift` 4.64%. Live I/O wrappers stay low by design—the suite tests the pure logic beside them.

## How to regenerate coverage

```bash
unset SCEDRA_LIVE_POSTHOG
xcodebuild test -project Scedra.xcodeproj -scheme Scedra \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -enableCodeCoverage YES \
  -resultBundlePath /tmp/Scedra.xcresult

xcrun xccov view --report /tmp/Scedra.xcresult
xcrun xccov view --report --json /tmp/Scedra.xcresult
xcrun xccov view --report --files-for-target Scedra.app /tmp/Scedra.xcresult
```

Do **not** check “Gather coverage” into the shared scheme if the goal is to leave production settings and `Scedra.xcscheme` unchanged; pass `-enableCodeCoverage YES` on the command line instead.
