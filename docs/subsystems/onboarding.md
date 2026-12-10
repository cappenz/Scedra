# Onboarding

## Purpose

First-run setup: welcome, analytics consent (separate sheet), and a three-step checklist (home, event, task) with a Capture coach for the first event. Existing users who already have home / a Scedra event / tasks are seeded as dismissed.

## Current implementation

### Persistence

`OnboardingProgress` (Codable): `welcomeSeen`, `dismissed`, `homeDone`, `eventDone`, `taskDone`. Stored under `scedra.onboarding` via `UserDefaultsOnboardingStore` (`OnboardingStore` protocol; `MemoryOnboardingStore` for tests).

### Guide (`OnboardingGuide`)

`@MainActor` `@Observable`:

- `seedIfNeeded(homeIsSet:hasScedraCreatedEvent:hasTasks:)` — existing-user short-circuit via `OnboardingExistingUser`.
- Checklist visibility: `welcomeSeen && !dismissed`.
- Steps: open Settings focused on home; Capture walkthrough phases (`captureModes` → `captureInput` → `review` → `saved`); Tasks tab with pending create.
- Skip / dismiss / reopen from Settings (`OnboardingSettingsEntry`).
- Analytics: `onboarding_started`, step completed/skipped (`welcome|home|event|task`), `onboarding_completed` when all three done.

### UI

- `OnboardingWelcomeView` — medium detent sheet after analytics prompt cleared.
- `OnboardingChecklistView` — card on Capture (`Get set up` 0–3).
- Coach banners / pulses driven by `eventWalkthrough` + `eventCoachEpoch` in `ContentView` / `OnboardingCoach`.

Handlers from `RootView`: calendar `savedAppointmentHandler` → `markEventDone`; tasks `placedTaskHandler` → `markTaskDone`; home address `@AppStorage` → `syncHome`.

## Intended behavior

New users see consent → welcome → checklist. Completing real actions (not only skip) marks steps. All done shows a short “You're set” then auto-dismisses checklist. Settings can reopen the checklist.

## Architecture

```mermaid
stateDiagram-v2
  [*] --> Consent: needsPrompt
  Consent --> Welcome: choice recorded
  Welcome --> Checklist: welcomeSeen
  Checklist --> HomeStep: start home
  Checklist --> EventCoach: start event
  Checklist --> TaskTab: start task
  EventCoach --> CaptureModes
  CaptureModes --> CaptureInput: mode picked
  CaptureInput --> Review: text ready
  Review --> Saved: Confirm success
  Saved --> Checklist: mark event done
  Checklist --> Done: allDone
  Done --> [*]: auto dismiss
```

## Key files / types

| Symbol | File |
|---|---|
| `OnboardingProgress`, `OnboardingStep`, `OnboardingExistingUser` | `Scedra/OnboardingProgress.swift` |
| `OnboardingStore`, `OnboardingGuide`, walkthrough enums | `Scedra/OnboardingStore.swift` |
| `OnboardingWelcomeView` | `Scedra/OnboardingWelcome.swift` |
| `OnboardingChecklistView` | `Scedra/OnboardingChecklistView.swift` |
| `OnboardingCoach` | `Scedra/OnboardingCoach.swift` |
| `OnboardingSettingsEntry` | `Scedra/OnboardingSettingsEntry.swift` |
| Sheet / seed wiring | `Scedra/ContentView.swift` (`RootView`) |

## Inputs / outputs

| Input | Output |
|---|---|
| Home set / Confirm / task placed | Step marks + analytics |
| Skip | Step done without “completed” semantics for analytics skip event |
| Settings reopen | `dismissed = false`, jump to Capture |

## Dependencies

UserDefaults, AnalyticsManager, PlaceResolver home key, CalendarStore / TaskRepository handlers, Settings sheet.

## State

`progress`, sheet flags (`showsWelcome`, `showsYoureSet`), pending UI requests (`tabRequest`, `pendingOpenSettings`, `pendingFocusHome`, `pendingTaskCreate`), `eventWalkthrough`.

## Errors / edge cases

- Users with prior data skip auto welcome/checklist.
- Event walkthrough clears after Confirm linger (~900 ms) or skip.
- Analytics consent sheet takes priority over welcome (`!AnalyticsManager.needsPrompt`).

## Privacy

Onboarding analytics events have empty or closed `step` tokens only — no personal content.

## Limitations

Welcome / checklist chrome strings are partly hard-coded English `Text("…")` in places (not always `ScedraString`); catalog coverage for newer strings is an open localization gap.

## Testing

`ScedraOnboardingTests` — seed, existing user, progress persistence, step transitions.

## Future

Finish string catalog coverage for onboarding/analytics chrome; keep coach tied to real Capture controls (no parallel fake UI).
