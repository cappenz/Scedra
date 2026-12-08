# Coverage plan: Scedra.app 45.19% → 60–70%

Planning only. No production Swift, UI, settings, entitlements, dependencies, signing, or scheme changes. No new tests implemented yet. Baseline from [`SUMMARY.md`](SUMMARY.md) / [`coverage-production.json`](coverage-production.json).

| | |
|---|---|
| Baseline | **45.19%** (12 641 / 27 975 lines) |
| Uncovered pool | **15 334** lines |
| To reach **60%** | need **~4 144** newly covered lines |
| To reach **70%** | need **~6 941** newly covered lines |

**Honesty check:** Without modifying production for testability, **~60% is a stretch goal** (domain gap-fill + deep EventKit + aggressive SwiftUI hosting). **~70% is not realistic** while large SwiftUI bodies and live MapKit/Vision/speech/notification code remain uninstrumentable. Prefer quality coverage of scheduling, extraction, calendar, drive-time, tasks, privacy, and persistence over chasing 70% via empty view smoke.

Constraints for later implementation (after approval): reuse existing mocks/DI; isolated simulator; no live PostHog (`SCEDRA_LIVE_POSTHOG` unset); no real user data; no redundant tests of already ~90%+ pure cores; do not commit/push from this agent unless asked.

---

## 1. Production files ranked by uncovered lines

Top 25 by **uncovered executable lines** (not by % alone). Full list: [`coverage-scedra-app-by-file.txt`](coverage-scedra-app-by-file.txt), [`coverage-scedra-app-files.csv`](coverage-scedra-app-files.csv).

| Rank | Uncovered | Exec | Covered | % | File |
|---:|---:|---:|---:|---:|---|
| 1 | 2475 | 2509 | 34 | 1.36% | `Scedra/ReviewView.swift` |
| 2 | 2426 | 2544 | 118 | 4.64% | `Scedra/CalendarTabView.swift` |
| 3 | 1224 | 1229 | 5 | 0.41% | `Scedra/Tasks/TaskEditorView.swift` |
| 4 | 1207 | 2182 | 975 | 44.68% | `Scedra/CalendarStore.swift` |
| 5 | 999 | 999 | 0 | 0.00% | `Scedra/SettingsView.swift` |
| 6 | 889 | 1829 | 940 | 51.39% | `Scedra/ContentView.swift` |
| 7 | 830 | 830 | 0 | 0.00% | `Scedra/Tasks/TasksTabView.swift` |
| 8 | 701 | 701 | 0 | 0.00% | `Scedra/HomeGapViews.swift` |
| 9 | 465 | 524 | 59 | 11.26% | `Scedra/SpeechCapture.swift` |
| 10 | 418 | 1167 | 749 | 64.18% | `Scedra/DayTimelineView.swift` |
| 11 | 366 | 1061 | 695 | 65.50% | `Scedra/PlaceResolver.swift` |
| 12 | 301 | 670 | 369 | 55.07% | `Scedra/CalendarTravelBackfill.swift` |
| 13 | 281 | 281 | 0 | 0.00% | `Scedra/OnboardingChecklistView.swift` |
| 14 | 268 | 655 | 387 | 59.08% | `Scedra/TravelEstimator.swift` |
| 15 | 223 | 350 | 127 | 36.29% | `Scedra/LeaveToNavigate.swift` |
| 16 | 209 | 209 | 0 | 0.00% | `Scedra/HomeGapRouter.swift` |
| 17 | 194 | 1528 | 1334 | 87.30% | `Scedra/CalendarCardParser.swift` |
| 18 | 189 | 189 | 0 | 0.00% | `Scedra/DriveChainDemo.swift` |
| 19 | 140 | 764 | 624 | 81.68% | `Scedra/DriveTimeLogic.swift` |
| 20 | 138 | 212 | 74 | 34.91% | `Scedra/LocationProvider.swift` |
| 21 | 124 | 124 | 0 | 0.00% | `Scedra/OnboardingWelcome.swift` |
| 22 | 114 | 389 | 275 | 70.69% | `Scedra/AnalyticsManager.swift` |
| 23 | 105 | 214 | 109 | 50.93% | `Scedra/Theme.swift` |
| 24 | 99 | 280 | 181 | 64.64% | `Scedra/AnalyticsConsentView.swift` |
| 25 | 93 | 432 | 339 | 78.47% | `Scedra/Tasks/TaskStore.swift` |

Most of the top of this list is SwiftUI or live I/O. Domain leverage is lower in the table but higher in **testability without production changes**.

### Already well covered — avoid redundant suites

| File | ~% | Note |
|---|---:|---|
| `DayTimelineLayout.swift` | 98.9% | Geometry done |
| `TaskAvailability.swift` | 98.9% | Placement rules done |
| `DriveChainLogic.swift` | 96.4% | Gap-fill only around keep/fallthrough after bugfix |
| `OnboardingProgress` / store | ~96% | Thin leftovers only |
| `EventExtractor.swift` | 94.5% | Avoid another full parser suite |
| `HomeGapLogic.swift` | 92.1% | Thin leftovers (`enrichFromMemory`, transit notes) |
| `ConfirmTravelGate` / day presentation helpers | high | Already in logic/timeline tests |

Fixing the seven failures ([`FAILURE-INVESTIGATION.md`](FAILURE-INVESTIGATION.md)) recovers correctness; it does **not** move overall % much.

---

## 2. What can be tested with existing infrastructure

### Existing seams (reuse; do not add production protocols)

| Seam | Use for |
|---|---|
| `MemoryTaskStore` / `MemoryTaskCalendarWriter` | Task placement, occupancy, reconcile, place retry |
| `MemoryOnboardingStore` / `OnboardingGuide(store:)` | Already strong; only thin gaps |
| `CalendarTravelBackfill.estimateProvider` | Drive reconcile without live `MKDirections` |
| `UserDefaults(suiteName:)` on PlaceMemory, DriveEventLinkStore, AnalyticsManager.defaults, theme, locale | Persistence |
| `AnalyticsManager.applySDKConsent` / `sessionConfiguration` | Privacy capture without network |
| Pure enums | `DriveTimeLogic` leftovers, `TravelEstimator` math/labels, `LeaveToNavigate` draft builders, `PlacePicker` statics, `ConflictLogic`, `PhotoCapturePolicy`, `SpeechCapturePolicy`, `OfficialAppointmentWindow`, `NearbyTransitStop` copy |
| Real `EKEventStore` on isolated simulator | `CalendarStore` write/read matrix (same pattern as `ScedraDriveChainStoreTests`) |
| `UIHostingController` | Smoke-host SwiftUI (already used for `DayTimelineView` / `ZZTimelineSnapshotTemp`) |

### Priority domains → concrete untested surface

**Scheduling / drive-time**

- `DriveEventLinkStore` save/remove/lookup with a private suite.
- `LeaveToNavigateNotifier.destinationFromDriveTitle`, `userInfo(for:)`, remaining `leaveBy` / draft / title / mode branches (pure `TodayItem` fixtures).
- `CalendarTravelBackfill.seedEstimates`, more `fill` miss paths, `siblingAppointmentIDs` / `timedOccurrences`, multi-stop reconcile via `estimateProvider`.
- Thin `DriveTimeLogic` / `TravelEstimator` label helpers (`localizedEachWay`, `displayedTravelLabel`, `accepts`) — **not** live `MKDirections`.

**Appointment extraction**

- Only true gaps in `CalendarCardParser` / OCR assembly after failure fixes — do not re-test `EventExtractor` happy paths.
- `DraftEvent.applyRememberedPlace`.

**Calendar management / persistence**

- Expand EventKit integration: `updateEventTimes`, `upsertTaskEvent` / `deleteTaskEvent`, `updateTravelNotes`, `writePlannedDrives` / linked drive write/remove, `conflicts`, `attachResolvedPin`, `inferredNeighbors`, `eventExists`, `hasScedraCreatedEvent`, `delete`, `EventScheduleEdit.replacingPlaceLine`.
- Honest split of `CalendarStore` (~2182 lines): ~15–20% pure helpers (mostly done); ~40–55% of remaining uncovered reachable via EventKit on the isolated simulator; the rest is access mapping / notification / Maps-adjacent branches.

**Task management**

- `TaskExample.makeTask`; repository calendar overloads, `calendarOccupancy`, `busyBlocks`, `reconcilePlacements`, unresolved place retry; `DefaultTaskAutoScheduler.dayCount`; `ScedraTask.clearSchedule` / `clearResolvedPin`; `PlaceMemory.rememberChoice`.

**Privacy**

- Remaining `AnalyticsManager` event wrappers (`scheduling*`, `locationSearch*`, `travelCalculation*`, `ai*`, `eventEdited/Deleted`, `taskViewed`, `elapsed`) with consent suite + no-op SDK hook. Never enable live PostHog in CI-style runs.

**Places (static only)**

- `inferredTrailingArea`, `displayArea`, `shortAddress`, `localSearchRegion`; `NearbyTransitStop` distance bands. Skip live geocode / `MKLocalSearch` / `PlaceSuggestions` completer.

---

## 3. Testing SwiftUI without modifying views

### Pure helpers already extracted (prefer these)

| Beside | Helpers | Status |
|---|---|---|
| `ReviewView` | `ConfirmTravelGate`, `ConfirmSchedule`, `ConfirmRouteSignature`, … | Mostly covered |
| `CalendarTabView` | `CalendarDayPresentation`, `CalendarDayHomeGap`, `CalendarNoticeHint`, `CalendarDayJump` | Covered in timeline tests |
| `ContentView` | `CaptureComposerPolicy` | Covered |
| `OnboardingCoach` | highlight rules | Covered |
| `TaskEditorView` | `TaskEditorSession`; **`TaskExample.makeTask` still uncovered** | Partial |
| `DayTimelineView` | layout in `DayTimelineLayout` | ~99% |

### Hosting without production changes

Mirror `ZZTimelineSnapshotTemp` / timeline host tests:

- Instantiate view with fixtures → `UIHostingController` → `sizeThatFits` / layout / non-crash.
- Candidates: remaining `DayTimelineView` chrome; `SettingsView`; `TasksTabView`; `HomeGapViews` cards; `CalendarTabView` with a `CalendarStore`; `TaskEditorView` create; optional idle `ReviewView`.

Expect **partial** body coverage only (happy-path layout). Do not claim deep Confirm/save interaction coverage without production seams or brittle UI automation.

### Cannot reasonably cover without production changes

| Barrier | Examples |
|---|---|
| SwiftUI interactive bodies | Confirm/save, edit sheets, most of `ReviewView` / `CalendarTabView` / `SettingsView` / `TasksTabView` / `TaskEditorView` / onboarding sheets |
| Hardcoded `EKEventStore` | Unit-mocking `CalendarStore` (integration only today) |
| Live MapKit | `TravelEstimator.estimate` / `mapsMinutes`, `HomeGapRouter` (209 lines @ 0%), live `PlaceResolver` search/geocode |
| `CLLocationManager` | `LocationProvider` delegate path |
| `UNUserNotificationCenter` | `reschedule` on leave-now / home-gap |
| Vision / speech / AV | `PhotoTextRecognizer.recognize`, `SpeechCapture`, `Speaker` |
| URL open | `MapsHandoff.open*` (builders already testable) |
| DEBUG demos | `DriveChainDemo`, `TimelineAccuracyDemo` — low product value |

---

## 4. Proposed test batches (after approval)

Conservative **new covered line** estimates. Fixing the seven failures is a parallel correctness track, not a coverage ladder.

### Batch A — Drive / leave / link persistence  
**Est. +220–320 lines** · Domain: drive-time / scheduling  

- `DriveEventLinkStore` suite tests; leave-now pure draft/title/destination helpers; thin `DriveTimeLogic` gaps.  
- Mocks: `UserDefaults` suites; synthetic `TodayItem` + notes.

### Batch B — CalendarTravelBackfill via `estimateProvider`  
**Est. +120–200 lines** · Domain: calendar / drive-chain  

- `seedEstimates`; `fill` edge paths; sibling/occurrence helpers; multi-stop reconcile.  
- Mocks: `estimateProvider`; injectable resolve/estimate/write where already supported; EventKit only when needed.

### Batch C — CalendarStore EventKit write/read matrix  
**Est. +450–650 lines** · Domain: calendar / persistence · **Largest non-UI lever**  

- Expand the isolated-simulator harness from `ScedraDriveChainStoreTests`.  
- Cover update/delete/upsert/conflicts/pins/neighbors/`eventExists` paths listed above.  
- Cleanup day windows in `tearDown` (already the pattern).

### Batch D — Analytics event API surface  
**Est. +80–110 lines** · Domain: privacy  

- Extend `ScedraAnalyticsTests` with remaining capture wrappers under deny/allow.  
- Keep `SCEDRA_LIVE_POSTHOG` unset; keep URLProtocol gate for release-behavior test.

### Batch E — Tasks + PlaceMemory  
**Est. +100–150 lines** · Domain: tasks / persistence  

- `MemoryTaskStore` + `MemoryTaskCalendarWriter`; stub place resolve; `PlaceMemory.defaults`.  
- `TaskExample.makeTask`, occupancy/reconcile/retry, clear schedule/pin, `applyRememberedPlace`.

### Batch F — Labels, theme, place statics, thin leftovers  
**Est. +150–220 lines** · Domain: scheduling / places / chrome math  

- TravelEstimator localization helpers; theme palettes; PlaceResolver static leftovers; `NearbyTransitStop` copy; home-gap `enrichFromMemory` / transit notes; speech-policy leftovers.  
- Pure only.

### Batch G — UIHosting smoke (only if chasing ≥60%)  
**Est. +800–1400 lines (high variance)** · Domain: UI surface  

- Host major tabs/cards without interacting through every button.  
- Accept flaky SwiftUI coverage attribution; prioritize non-crash + layout over pixel asserts.

### Batch H — Do not prioritize for coverage %

`HomeGapRouter`, live `TravelEstimator` Maps, `LocationProvider`, `SpeechCapture`, Vision recognize, `MapsHandoff.open*`, DEBUG demos, deeper Confirm UI without extraction.

---

## 5. Estimated path to the target

| Path | Est. new lines | Approx. result |
|---|---:|---|
| Domain only (A–F) | ~1 100–1 650 | **~49–51%** |
| Domain + hosting (A–G) | ~2 000–3 000 | **~52–56%** |
| Aggressive G + max C | ~3 500–4 200 | **~58–60%** (soft ceiling without production seams) |
| Toward 70% | need ~6 941 | **Not realistic** without covering most Review/Calendar/Settings/Tasks bodies and/or live I/O |

**Recommended goal after approval:** land **A–F** fully (high-signal domain), run EventKit **C** thickly on the isolated simulator, then decide whether **G** is worth the noise to push toward 60%. Treat **70%** as requiring a separate, approved production-testability effort (not this plan).

### Sequencing

1. Apply approved items from [`FAILURE-INVESTIGATION.md`](FAILURE-INVESTIGATION.md) (test-only #1; catalog #5; production bugs only if approved).  
2. Batches **A, D, E, F** (fast, pure).  
3. Batches **B, C** (EventKit / backfill).  
4. Batch **G** only if 60% remains the hard target.  
5. Rerun full suite with `-enableCodeCoverage YES` on the isolated simulator; publish before/after in `docs/testing/`; verify with `git diff` that no production Swift changed unless those changes were explicitly approved.

---

## 6. What this plan will not do

- Modify production Swift, UI, settings, entitlements, dependencies, signing, or `Scedra.xcscheme` unless the user explicitly approves a listed production bugfix.  
- Refactor for testability (no new protocols around `EKEventStore` / `MKDirections` / Vision).  
- Send live analytics or touch personal calendar accounts.  
- Add redundant parser/drive-chain/home-gap happy-path tests.  
- Skip or weaken the seven failing tests to inflate pass rate or coverage.
