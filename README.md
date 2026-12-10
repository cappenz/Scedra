# Scedra

Speak it, snap it, or type it. Review the card. **Confirm** writes Apple Calendar.

Scedra is not a Calendar clone. Capture builds a draft; you check it; then it becomes a real EventKit event. Tasks land in free time. Leave-by and conflict cards keep the day livable.

## Core features

- **Capture** — Voice, Photo, or Type → review card → Confirm (only EventKit write)
- **Calendar day** — travel / leave-by, Don’t-go-home, and conflict cards (advisory; never silently moves events)
- **Tasks** — place work into free slots with buffers and optional travel overlap chips
- **Onboarding** — optional setup guide (home, first event, first task); revisit from Settings
- **Privacy** — optional PostHog product analytics after explicit consent; no event titles, places, transcripts, or contacts leave the device

## Technology stack

| Layer | Choice |
|---|---|
| UI | SwiftUI (iOS 18.6+ deployment) |
| Calendar | EventKit |
| Maps / places | MapKit (`MKDirections`, `MKLocalSearch`) |
| Speech / OCR | Speech framework, Vision |
| Analytics | [PostHog iOS](https://github.com/PostHog/posthog-ios) (opt-in) |
| Persistence | UserDefaults + on-device files (no Scedra backend) |
| Localization | `Localizable.xcstrings` — UI follows the phone language (en/fr/es/de) |

## High-level architecture

```text
ScedraApp → RootView (tabs: Capture | Calendar | Tasks)
              ├── CalendarStore (EventKit)
              ├── TaskRepository
              ├── OnboardingGuide
              └── AnalyticsManager (PostHog, consent-gated)
```

Capture builds `DraftEvent` values via `EventExtractor` / OCR / speech. `ReviewView` resolves places and travel, then Confirm calls `CalendarStore.save`. Domain planning (`DriveChainLogic`, `HomeGapLogic`, `ConflictLogic`, `TaskAvailability`) stays pure where possible so XCTest can cover it without live Maps.

See [docs/architecture/overview.md](docs/architecture/overview.md).

## Repository structure

```text
Scedra/                 App sources (SwiftUI + domain + device services)
ScedraTests/            XCTest suite
docs/                   Architecture, subsystems, UI/UX, analytics, future work, testing
privacy.html            Public privacy policy
scripts/                Helper scripts
Scedra.xcodeproj/       Xcode project + SPM (PostHog)
```

Documentation index: [docs/README.md](docs/README.md).

## Requirements

- macOS with **Xcode** (iOS 18.6 SDK / deployment target)
- iPhone or Simulator
- **Calendar** access (EventKit) to read the day and Confirm a write
- **Microphone** / speech for Voice; **Camera** / Photos for Photo
- **Location** for travel, leave-by, and Don’t-go-home
- Network for MapKit (and optional PostHog after consent)

## Development setup

1. Clone the repo and open `Scedra.xcodeproj` in Xcode.
2. Wait for SPM to resolve **PostHog** (see `Scedra.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` when present).
3. Select an iPhone simulator or a signed device.
4. Run.

Do not commit secrets, `.env` files, signing certificates, or local Xcode user data. The PostHog **project token** in `AnalyticsManager` is a public client token, not a private API key.

### Environment / analytics

| Variable / flag | Purpose |
|---|---|
| *(none required for local runs)* | Analytics defaults off until in-app consent |
| `SCEDRA_LIVE_POSTHOG=1` | Opt-in for the rare live geoIP XCTest (skipped otherwise) |
| DEBUG builds | `AnalyticsManager` enables PostHog `debug` + `Logger` category `analytics` |

## Testing

```bash
unset SCEDRA_LIVE_POSTHOG
xcodebuild test -project Scedra.xcodeproj -scheme Scedra \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -enableCodeCoverage YES
```

| Metric | Value (prior coverage campaign) |
|---|---|
| Tests | 511+ (suite grows with analytics/onboarding coverage) |
| App coverage | **56.27%** baseline after domain/EventKit batches — see [docs/testing/](docs/testing/) |

- Overview: [docs/testing/TESTING.md](docs/testing/TESTING.md)
- Known intentional failures: [docs/testing/KNOWN_ISSUES.md](docs/testing/KNOWN_ISSUES.md)
- Coverage artifacts: [docs/testing/coverage-full.txt](docs/testing/coverage-full.txt)

### Debugging tips

- Consent / analytics: Settings → Privacy; DEBUG console filter subsystem `appenz.Scedra` category `analytics`
- Calendar: use a simulator with **no personal accounts**; grant Calendar via `simctl privacy`
- Drive chain: DEBUG demos via env flags in `DriveChainDemo` / `TimelineAccuracyDemo` when enabled

## Documentation map

| Section | Link |
|---|---|
| Docs home | [docs/README.md](docs/README.md) |
| Architecture | [docs/architecture/overview.md](docs/architecture/overview.md) |
| UI/UX specs | [docs/ui-ux/screens-and-flows.md](docs/ui-ux/screens-and-flows.md) |
| Analytics events | [docs/analytics/events.md](docs/analytics/events.md) |
| Subsystems | [docs/subsystems/](docs/subsystems/) |
| Future designs | [docs/future/](docs/future/) |
| Testing | [docs/testing/](docs/testing/) |
| Privacy policy | [privacy.html](privacy.html) |

### Subsystem docs

- [Application lifecycle](docs/subsystems/application-lifecycle.md)
- [Capture & NLP](docs/subsystems/capture-and-nlp.md)
- [Calendar integration](docs/subsystems/calendar-integration.md)
- [Event confirm](docs/subsystems/event-confirm.md)
- [Tasks](docs/subsystems/tasks.md)
- [Scheduling conflicts](docs/subsystems/scheduling-conflicts.md)
- [Travel time](docs/subsystems/travel-time.md)
- [Notifications](docs/subsystems/notifications.md)
- [Onboarding](docs/subsystems/onboarding.md)
- [Analytics (PostHog)](docs/subsystems/analytics-posthog.md)
- [Persistence](docs/subsystems/persistence.md)
- [Permissions & privacy](docs/subsystems/permissions-privacy.md)
- [Localization](docs/subsystems/localization.md)
- [Testing infrastructure](docs/subsystems/testing.md)
