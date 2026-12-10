# Calendar integration

## Purpose

Read the user’s Apple Calendar day(s), present Today / Calendar UI, and write appointments (plus optional travel siblings) only when Confirm or an explicit edit/delete runs. Scedra is not a Calendar clone.

## Current implementation

`CalendarStore` (`@MainActor`, `@Observable`) wraps `EKEventStore`:

- Access: prefer full access; fall back to write-only; map denied/unknown.
- Loads: `loadToday()`, `loadSelectedDay()`, `events(on:)`, occupancy helpers for tasks.
- Writes: `save(_:travel:replacing:…)`, edit helpers, delete, drive reconcile / travel backfill.
- Models: `TodayItem` (UI row), `SelectedAppointment` (occurrence identity for recurring events), `CalendarAccess`, `CalendarStoreError`.

Notes use `EventNotes` marker `Added by Scedra`, travel detail lines, and `Original:` wording. Local map: `OriginalTextStore` / `OriginalImageStore` keyed by event id.

Drive siblings and home-gap refresh are kicked from store reloads / app-active with debounce (`DriveRefreshScheduler`).

## Intended behavior

- Confirm is the primary create path for Scedra appointments.
- Existing Apple Calendar events keep EventKit start/end; Scedra may add notes + separate drive events, never silently move the appointment.
- New Scedra events may pad the block when Settings placement is “Part of the event”.
- Deletes forget IDs so stale EventKit queries cannot resurrect rows.
- Write-only access: retain in-memory `EKEvent` for delete when refetch is impossible.

## Architecture

```mermaid
flowchart TB
  UI[CalendarTabView / ContentView Today / DayTimelineView] --> CS[CalendarStore]
  CS --> EK[EKEventStore]
  CS --> Notes[EventNotes / SavedAppointmentInfo]
  CS --> Drive[DriveTimeLogic / DriveChainLogic]
  CS --> Backfill[CalendarTravelBackfill]
  CS --> Orig[OriginalTextStore]
  Review[ReviewView Confirm] --> CS
  Tasks[TaskRepository] --> CS
```

## Key files / types

| Symbol | File |
|---|---|
| `CalendarStore`, `TodayItem`, `CalendarStoreError`, `CalendarSaveGate` | `Scedra/CalendarStore.swift` |
| `EventNotes`, `SavedAppointmentInfo`, `OriginalTextStore` | `Scedra/OriginalTextStore.swift` |
| `CalendarTabView` | `Scedra/CalendarTabView.swift` |
| `DayTimelineView`, `DayTimelineLayout` | `Scedra/DayTimelineView.swift`, `DayTimelineLayout.swift` |
| `EventMatchLogic` | `Scedra/ConflictLogic.swift` |
| `CalendarTravelBackfill` | `Scedra/CalendarTravelBackfill.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Access grant | `CalendarAccess` + Today/day arrays |
| `DraftEvent` + optional `TravelEstimate` / `DriveTimePlan` | EventKit event id or `CalendarStoreError` |
| Day selection | `selectedDayEvents` |
| Store-changed notification | Reload + optional drive reconcile |

## Dependencies

EventKit, CoreLocation (structured location), MapKit (via travel path), UserDefaults (home address for labels), analytics (`calendar_permission_result`, `event_created`, `event_edited`, `event_deleted`, `drive_time_added`).

## State

`today`, `selectedDay`, `selectedDayEvents`, `access`, forgotten IDs, retained events, drive reconcile queues, last confirm timings (DEBUG logging).

## Errors / edge cases

| Error | Meaning |
|---|---|
| `noAccess` | Permission missing |
| `noCalendar` | No default calendar |
| `missingDateOrTime` | Save gate failed |
| `saveFailed` / `deleteFailed` | EventKit message |
| `travelBlocksFailed(savedID:)` | Appointment saved; drive siblings failed — retry must update that id |

Recurring events: match by occurrence (`occurrenceKey`, `EventMatchLogic.isShownOccurrence`). Travel-padded blocks match via `isTravelPaddedBlock` slop (up to 4 hours).

## Privacy

Calendar titles, times, locations, and notes (including original wording) live in EventKit and may sync via the user’s calendar account. Analytics only records permission outcome and closed success/failure tokens — never titles or places.

## Limitations

- Drive chain mid-pass Maps gaps can delete a last-good sibling in a known zero-gap case ([../future/zero-gap-drive-replan.md](../future/zero-gap-drive-replan.md)).
- Write-only mode cannot re-query the store for verification the same way full access can.

## Testing

`ScedraCoverageCalendarStoreTests`, `ScedraDriveChainStoreTests`, integration against empty local simulator calendar. No personal accounts in CI/dev coverage runs.

## Future

Harden drive replan gates; keep EventKit main-actor invariant when adding async Maps steps.
