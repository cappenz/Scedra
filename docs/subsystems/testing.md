# Testing

## Purpose

Document how `ScedraTests` is organized and how engineers should run it. Detailed metrics, coverage artifacts, and known failures live under [../testing/](../testing/) — preserve that tree; this page is the subsystem-oriented summary.

## Current implementation

- Target: `ScedraTests` (XCTest), `@testable import Scedra`.
- Styles in use: black-box extractor paths, white-box pure helpers, adversarial OCR/time and analytics sanitizer cases, subsystem drive/home-gap, EventKit integration on an empty local simulator calendar, SwiftUI hosting coverage batches (`ScedraCoverage*.swift`).
- Live PostHog stays off (`SCEDRA_LIVE_POSTHOG` unset). Analytics tests inject suite UserDefaults and stub `applySDKConsent`.

### Representative files

| File | Focus |
|---|---|
| `ScedraLogicTests.swift` | Extractor, travel minutes, string catalog |
| `ScedraCaptureTests.swift` | Speech/photo policies, OCR transcript expectations |
| `ScedraPhotoTimeTests.swift` | Hostile OCR clocks |
| `ScedraDriveTimeTests.swift` / `ScedraDriveChainStoreTests.swift` | Drive plans + store |
| `ScedraHomeGapTests.swift` | Don’t-go-home logic |
| `ScedraPlaceTests.swift` / `ScedraPlaceNetworkTests.swift` | Place picker |
| `ScedraTaskTests.swift` | Tasks / placement |
| `ScedraOnboardingTests.swift` | Checklist / seed |
| `ScedraAnalyticsTests.swift` | Allowlist / consent |
| `ScedraCoverage*.swift` | Coverage batches |

## Intended behavior

Six known failures remain red on purpose (real product bugs / catalog gaps). Do not skip or weaken them. See [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md).

## Architecture

Tests call production types directly. Integration tests use real `EKEventStore` on a simulator without personal accounts. Network Maps tests are isolated or optional where marked.

## Key files / types

Docs: [../testing/TESTING.md](../testing/TESTING.md), [SUMMARY.md](../testing/SUMMARY.md), [COVERAGE-PLAN.md](../testing/COVERAGE-PLAN.md), [FAILURE-INVESTIGATION.md](../testing/FAILURE-INVESTIGATION.md).

Root pointer: [../../TESTING.md](../../TESTING.md).

## Inputs / outputs

`xcodebuild test` with code coverage → pass/fail + `.xcresult` / exported coverage under `docs/testing/` when saved from a run.

Example shape (from saved docs; adjust destination id locally):

```bash
unset SCEDRA_LIVE_POSTHOG
xcodebuild test \
  -project Scedra.xcodeproj \
  -scheme Scedra \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -enableCodeCoverage YES
```

## Dependencies

Xcode, iOS Simulator, EventKit on empty local calendar, optional `simctl privacy` grants for calendar/location in coverage runs.

## State

Tests must reset UserDefaults suites / memory stores they touch. Avoid relying on developer personal calendars.

## Errors / edge cases

Known failing tests (high): zero-gap drive replan; place picker named-town / live Maps shapes. Medium: OCR readable transcript; string catalog completeness.

## Privacy

No personal calendar data; no live analytics in standard runs.

## Limitations

Large SwiftUI bodies and live Vision/speech/Maps paths resist coverage without production seams. Latest documented app coverage ~56% — see testing SUMMARY.

## Testing (meta)

When adding tests: meaningful assertions only; no empty smoke padding; do not change production Swift or catalog unless explicitly approved for that workstream.

## Future

Production fixes for known issues; catalog fills; optional seams for higher coverage if product approves.
