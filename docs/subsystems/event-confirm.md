# Event Confirm (Review → save)

## Purpose

Let the user edit a draft card (title, time, place, travel mode, extras) and write it to Apple Calendar only when they tap **Confirm**. Confirm may also wait for place resolution and Maps travel, or proceed without travel if the user chooses.

## Current implementation

`ReviewView` binds a `[DraftEvent]` array (multi-draft swipe). On appear / field changes it:

1. Resolves place via `PlaceResolver.lookup` (options chooser when ambiguous).
2. Estimates travel via `TravelEstimator` when `shouldEstimate` is true.
3. Computes drive plan (`DriveTimeLogic`) and conflict list (`CalendarStore.conflicts`).
4. On Confirm: `CalendarSaveGate.readyToSave` → optional travel wait → `calendar.save(...)`.

Progress strings: “Saving event…”, “Calculating travel time…”, “Saving travel…”.

Analytics: `scheduling_completed` / `scheduling_failed`, while `CalendarStore.save` emits `event_created` / `first_event_created` / `drive_time_added`. `event_edited` on calendar edits elsewhere.

## Intended behavior

- Displayed clock window is enough to save even if extractor left `hasDate`/`hasTime` false (`acceptDisplayedDateAndTime`).
- Travel is helpful but not mandatory; user can save without travel when prompted.
- Appointment save commits before drive siblings; `travelBlocksFailed` keeps the appointment and stores `savedEventID` for retry.
- Successful Confirm advances onboarding event step via `savedAppointmentHandler` and clears the Capture composer.

## Architecture

```mermaid
sequenceDiagram
  participant R as ReviewView
  participant P as PlaceResolver
  participant T as TravelEstimator
  participant D as DriveTimeLogic
  participant C as CalendarStore

  R->>P: lookup(query)
  P-->>R: best / options
  R->>T: estimate route
  T-->>R: TravelEstimate?
  R->>D: plan(official, travel, placement)
  D-->>R: DriveTimePlan
  R->>C: conflicts(overlapping:)
  Note over R: User taps Confirm
  R->>C: save(draft, travel, drivePlan)
  alt travel siblings fail
    C-->>R: travelBlocksFailed(savedID)
  else ok
    C-->>R: event id
    R->>R: next draft or onFinished + dismiss
  end
```

## Key files / types

| Symbol | File |
|---|---|
| `ReviewView` | `Scedra/ReviewView.swift` |
| `DraftEvent`, typed time helpers | `Scedra/DraftEvent.swift` |
| `CalendarSaveGate`, `CalendarStore.save` | `Scedra/CalendarStore.swift` |
| `DriveTimeLogic`, `DriveTimePlacement` | `Scedra/DriveTimeLogic.swift` |
| `TravelEstimator`, `TravelEstimate` | `Scedra/TravelEstimator.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| `[DraftEvent]`, calendar store | Edited drafts, place options, travel line, conflict cards |
| Confirm tap | EventKit write + analytics; dismiss or next draft |
| Allow missing travel | Save without Maps minutes |

## Dependencies

MapKit (directions), EventKit via store, PlaceMemory on successful pin, OriginalTextStore after save, OnboardingGuide handler, AnalyticsManager.

## State

`index`, `drafts`, `isSaving`, `saveStatus`, `travelPrompt`, `errorMessage`, `conflicts`, `placeOptions`, `savedEventID` (retry after partial travel failure), route signature / timing metrics.

## Errors / edge cases

- Typed fields unreadable → fail unless displayed window exists.
- Missing date/time after gate → `missing_time`.
- Place chooser open without pin → ask to pick or save without travel.
- Route signature changed mid-wait → ask to confirm again.
- Locale-formatted clocks (narrow spaces) must not block Confirm when the card already shows a window.

## Privacy

Draft content stays on device until written to EventKit. PostHog gets only method, durations, booleans (`travel_requested`, `conflict_detected`), and closed error categories.

## Limitations

Confirm can feel slow when Maps is cold; spinner + status strings mitigate. Multi-draft Confirm advances one-by-one.

## Testing

Logic tests around `CalendarSaveGate`, drive plans, and calendar store integration. UI hosting coverage exercises Review surfaces without live Maps when stubbed.

## Future

Keep travel wait cancellable; continue separating appointment commit from sibling writes for safer retries.
