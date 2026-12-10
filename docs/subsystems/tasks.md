# Tasks

## Purpose

A task is something to finish. Scedra parks it in free calendar time (with buffers and optional allowed overlaps) and can write that slot to Apple Calendar. Calendar appointments are never silently moved to make room.

## Current implementation

- Model: `ScedraTask` (title, notes, duration, deadline, location/pin, `requiresTravel`, `allowedOverlaps`, importance, schedule, EventKit id).
- Persistence: `TaskStore` protocol → `UserDefaultsTaskStore` (`scedra.tasks` JSON) or `MemoryTaskStore` for tests.
- Repository: `TaskRepository` (`@Observable`) — upsert, `placeAndSave`, complete, delete, prune completed after 24h, place-pin retry.
- Scheduling: `DefaultTaskAutoScheduler` + `TaskAvailability` / `TaskPlacement` — prefer in-hours slots finishing by evening, ~10 minute buffer (never under 5), important tasks may bump normal Scedra tasks only.
- Overlap: `TaskOverlapKind` — driving/walking/waiting/transit may host a task if listed; class/meeting/focusedWork never host.
- Calendar write: `TaskCalendarWriter` (implemented by `CalendarStore`).
- Place: `TaskPlaceLookup` / `PlaceResolver`; unresolved pins retry on tab/scene active.
- UI: `TasksTabView`, `TaskEditorView`.

Analytics: `task_created`, `task_viewed`, `task_completed`, `task_deleted`; place search events when the editor resolves locations.

## Intended behavior

- Prefer slots that finish by **8pm** with a buffer next to exclusive blocks.
- Exclusive by default; allowed overlap is opt-in per kind.
- If the chosen time does not fit, nothing else moves — clear or pick another time.
- Completing a task does not delete its calendar event immediately; prune removes completed rows ~24h after completion and cleans EventKit when appropriate.
- Deleting a calendar event that belongs to a task removes the matching Scedra task (via `deletedEventIDsHandler` / store-changed checks).

## Architecture

```mermaid
flowchart TB
  UI[TasksTabView / TaskEditorView] --> Repo[TaskRepository]
  Repo --> Store[TaskStore UserDefaults]
  Repo --> Sched[DefaultTaskAutoScheduler]
  Repo --> Busy[TaskAvailability occupancy]
  Busy --> Cal[CalendarStore occupancyItems]
  Repo --> Writer[TaskCalendarWriter]
  Writer --> EK[EventKit]
  Repo --> Place[TaskPlaceLookup / PlaceResolver]
```

## Key files / types

| Symbol | File |
|---|---|
| `ScedraTask`, `TaskImportance`, `TaskProgressStatus` | `Scedra/Tasks/ScedraTask.swift` |
| `TaskRepository`, `UserDefaultsTaskStore` | `Scedra/Tasks/TaskStore.swift` |
| `TaskAutoScheduler`, `DefaultTaskAutoScheduler` | `Scedra/Tasks/TaskAutoScheduler.swift` |
| `TaskOverlap`, `TaskOverlapKind` | `Scedra/Tasks/TaskOverlap.swift` |
| `TaskAvailability` | `Scedra/Tasks/TaskAvailability.swift` |
| `TaskCalendarWriter` | `Scedra/Tasks/TaskCalendarWriter.swift` |
| `TaskPlaceLookup` | `Scedra/Tasks/TaskPlaceLookup.swift` |
| `TasksTabView`, `TaskEditorView` | `Scedra/Tasks/*.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Editor fields + busy blocks | Placed `scheduledStart`/`End` + optional EventKit id |
| Complete toggle | `isCompleted` + analytics |
| Calendar deletion of task event | Task removed from repository |

## Dependencies

EventKit (via calendar writer), PlaceResolver/MapKit when `requiresTravel` or location text exists, OnboardingGuide `placedTaskHandler`, AnalyticsManager.

## State

In-memory `tasks` array mirrored to UserDefaults; `isResolvingPlaces` / debounce for pin retry; `placedTaskHandler` for onboarding.

## Errors / edge cases

- No fitting slot → task may remain unplaced (`scheduledStart` nil).
- `honorSchedule` keeps user-picked times when they still fit; otherwise falls back.
- Travel minutes for tasks require a pinned place (`hasPinnedPlace`); label-only locations do not invent drive time.
- Auto-complete when `scheduledEnd < now` without removing the calendar block until prune.

## Privacy

Task text and locations stay on device / EventKit. Analytics events carry no title or notes.

## Limitations

Comment in `TaskStore`: SwiftData could adopt the protocol later. Auto-scheduler does not create travel legs for tasks in the same way Confirm does for appointments (travel is for estimates / placement constraints when pinned).

## Testing

`ScedraTaskTests`, `ScedraCoverageTasksMemoryTests`, availability/overlap unit tests.

## Future

Richer travel-aware placement; SwiftData persistence if UserDefaults size becomes limiting.
