# Scedra documentation

Onboarding index for engineers working on the Scedra iOS app. Source of truth is the Swift under `Scedra/`; these pages summarize architecture, subsystems, UI, analytics, and planned work.

## Start here

| Doc | What it covers |
|---|---|
| [architecture/overview.md](architecture/overview.md) | Layers, TabView root, EventKit / Maps / analytics data flow |
| [ui-ux/screens-and-flows.md](ui-ux/screens-and-flows.md) | Screens, navigation, theme, accessibility |
| [analytics/events.md](analytics/events.md) | PostHog event reference, consent, sanitizer, Sessions vs Activity |
| [testing/](testing/) | Suite overview, coverage, known failures ([TESTING.md](testing/TESTING.md)) |

## Subsystems

| Doc | Area |
|---|---|
| [subsystems/application-lifecycle.md](subsystems/application-lifecycle.md) | `ScedraApp`, `RootView`, scene phase, cold start |
| [subsystems/capture-and-nlp.md](subsystems/capture-and-nlp.md) | Voice / photo / type → `EventExtractor` drafts |
| [subsystems/calendar-integration.md](subsystems/calendar-integration.md) | EventKit, `CalendarStore`, Today / day views |
| [subsystems/event-confirm.md](subsystems/event-confirm.md) | Review → Confirm write path |
| [subsystems/tasks.md](subsystems/tasks.md) | Task model, auto-schedule, calendar sync |
| [subsystems/scheduling-conflicts.md](subsystems/scheduling-conflicts.md) | Overlap detection and conflict cards |
| [subsystems/travel-time.md](subsystems/travel-time.md) | Maps estimates, drive chain, leave-by |
| [subsystems/notifications.md](subsystems/notifications.md) | Leave-to-navigate and home-gap reminders |
| [subsystems/onboarding.md](subsystems/onboarding.md) | Welcome, checklist, coach walkthrough |
| [subsystems/analytics-posthog.md](subsystems/analytics-posthog.md) | Consent, SDK config, privacy allowlist |
| [subsystems/persistence.md](subsystems/persistence.md) | UserDefaults keys, original text/image, place memory |
| [subsystems/permissions-privacy.md](subsystems/permissions-privacy.md) | Usage descriptions, privacy policy, tracking |
| [subsystems/localization.md](subsystems/localization.md) | Phone language, `ScedraString`, string catalog |
| [subsystems/testing.md](subsystems/testing.md) | XCTest layout and how to run |

## Future / proposed

Design notes for incomplete items (not implemented): [future/](future/).

| Doc | Topic |
|---|---|
| [future/string-catalog-localization.md](future/string-catalog-localization.md) | Incomplete `Localizable.xcstrings` keys |
| [future/place-picker-fixes.md](future/place-picker-fixes.md) | Named-town and Maps picker hardening |
| [future/ocr-readable-transcript.md](future/ocr-readable-transcript.md) | Portal / chat OCR transcript readability |
| [future/zero-gap-drive-replan.md](future/zero-gap-drive-replan.md) | Back-to-back drive sibling replan |
| [future/richer-permissions-analytics.md](future/richer-permissions-analytics.md) | Wire `permission_result` / feature tokens |

## Repo map (quick)

```
Scedra/                 App target (SwiftUI + EventKit + MapKit + Vision + Speech)
ScedraTests/            XCTest target
docs/                   This documentation tree
privacy.html            Hosted privacy policy (also summarized in-app)
README.md               Product overview and build steps
```

Deployment target and SDK expectations are in the root [README.md](../README.md). Do not commit secrets, signing material, or local Xcode user data. The PostHog **project token** in `AnalyticsManager` is a public client token (not a secret API key).
