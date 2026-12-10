# Architecture overview

Scedra is a SwiftUI iOS app: capture builds a **draft**, Review lets the user edit it, and **Confirm** is the only path that writes a real EventKit event. Tasks park in free time and may also write EventKit blocks. Travel, leave-by, and conflict cards advise; they do not silently move appointments.

## Layers

| Layer | Responsibility | Primary types |
|---|---|---|
| App / UI | Tabs, sheets, theme, capture composer | `ScedraApp`, `RootView`, `ContentView`, `CalendarTabView`, `TasksTabView`, `ReviewView`, `SettingsView` |
| Domain logic | Pure planning and parsing (testable without EventKit) | `EventExtractor`, `ConflictLogic`, `DriveTimeLogic`, `DriveChainLogic`, `HomeGapLogic`, `TaskAutoScheduler`, `TravelEstimator` (pure helpers) |
| Device services | Permissions, Maps, Vision, Speech, notifications | `CalendarStore`, `PlaceResolver`, `LocationProvider`, `SpeechCapture`, `PhotoTextRecognizer`, `LeaveToNavigateNotifier`, `HomeGapNotifier` |
| Persistence | Local prefs and caches | UserDefaults-backed stores (`TaskStore`, `OnboardingStore`, `PlaceMemory`, `OriginalTextStore`, …) |
| Analytics | Opt-in PostHog usage events | `AnalyticsManager`, `AnalyticsConsentView` |

There is **no Scedra backend** and **no user accounts**. Calendar sync uses the account the user already configured in iOS Calendar. Maps / speech use Apple frameworks; optional analytics uses PostHog US cloud after consent.

## Root composition

```mermaid
flowchart TB
  App[ScedraApp] --> Root[RootView]
  Root --> Cap[Capture tab - ContentView]
  Root --> Cal[Calendar tab - CalendarTabView]
  Root --> Tasks[Tasks tab - TasksTabView]
  Root --> Consent[AnalyticsConsentView sheet]
  Root --> Welcome[OnboardingWelcomeView sheet]
  Cap --> Review[ReviewView]
  Cap --> Settings[SettingsView]
  Cal --> Settings
  Tasks --> Editor[TaskEditorView]
  Root -.->|shared| Store[CalendarStore]
  Root -.->|shared| Repo[TaskRepository]
  Root -.->|environment| Guide[OnboardingGuide]
```

`RootView` owns one `CalendarStore`, one `TaskRepository`, and one `OnboardingGuide`, injects the guide via `.environment`, and wires handlers so Confirm / task placement advance onboarding and calendar deletions prune matching tasks.

## Capture → Confirm data flow

```mermaid
sequenceDiagram
  participant User
  participant Capture as ContentView
  participant NLP as EventExtractor / OCR / Speech
  participant Review as ReviewView
  participant Places as PlaceResolver
  participant Travel as TravelEstimator
  participant Cal as CalendarStore
  participant EK as EventKit

  User->>Capture: Voice / Photo / Type
  Capture->>NLP: transcript or typed text
  NLP-->>Capture: [DraftEvent]
  Capture->>Review: showReview
  Review->>Places: lookup location
  Review->>Travel: MKDirections estimate
  User->>Review: Confirm
  Review->>Cal: save(draft, travel, drivePlan)
  Cal->>EK: save event + optional drive siblings
  Cal-->>Review: success or CalendarStoreError
```

Failed saves leave the capture composer and draft intact (`CaptureComposerPolicy` clears text only after a successful Confirm).

## Day planning data flow

```mermaid
flowchart LR
  EK[EventKit store] --> CS[CalendarStore loadToday / loadSelectedDay]
  CS --> Items[TodayItem rows]
  Items --> Timeline[DayTimelineView]
  Items --> HG[HomeGapRouter / HomeGapLogic]
  Items --> DC[DriveChainLogic reconcile]
  DC --> Maps[MKDirections]
  HG --> Maps
  DC --> EK
  HG --> Notif[HomeGapNotifier]
  Items --> Leave[LeaveToNavigatePlanner]
  Leave --> LeaveN[LeaveToNavigateNotifier]
```

Drive reconcile prefers writing sibling “Drive to …” events (or padding new Scedra events per Settings). Home-gap suggestions appear as cards and optional local notifications. Nothing rewrites an appointment’s official times without an explicit edit.

## Cross-cutting rules

- **EventKit on main actor.** `CalendarStore` is `@MainActor`; Confirm used to race off-main and “succeed” without a real event.
- **Official time vs padded block.** Notes carry `Appointment:` / drive / leave-by lines (`EventNotes` / `SavedAppointmentInfo`). UI prefers official windows when present.
- **Consent before analytics.** Missing choice = off. Swipe-down on the prompt = deny.
- **Closed analytics allowlist.** No titles, places, transcripts, or coordinates leave the device via PostHog.
- **Phone language.** UI chrome follows `Locale.autoupdatingCurrent` via `ScedraString`; captured titles stay as spoken / typed / OCR’d.

## Key entry files

| File | Role |
|---|---|
| `Scedra/ScedraApp.swift` | `@main`, locale, notification delegate |
| `Scedra/ContentView.swift` | `RootView` + Capture tab |
| `Scedra/CalendarStore.swift` | EventKit facade |
| `Scedra/ReviewView.swift` | Draft edit + Confirm |
| `Scedra/AnalyticsManager.swift` | PostHog wrapper |
| `Scedra/Theme.swift` | Palettes and shared chrome |
| `privacy.html` | Public privacy policy |

## Related

- Subsystem deep-dives: [../subsystems/](../subsystems/)
- Screens: [../ui-ux/screens-and-flows.md](../ui-ux/screens-and-flows.md)
- Analytics catalog: [../analytics/events.md](../analytics/events.md)
