# Scheduling conflicts

## Purpose

Surface overlapping timed events so the user can see a conflict before or while saving. Touching endpoints are fine; overlapping interiors are not. Scedra never silently moves events to resolve conflicts.

## Current implementation

### Core overlap

`ConflictLogic.overlaps(start:end:otherStart:otherEnd:)` — true when `start < otherEnd && end > otherStart`.

### Calendar query

`CalendarStore.conflicts(overlapping:end:excluding:)` loads events in range and filters with `ConflictLogic`, returning `[CalendarConflict]` (id, title, start, end).

### UI

- **Review** — builds conflicts for the planned appointment window and any planned drive blocks; shows conflict cards; passes `conflictDetected` into `scheduling_completed`.
- **Calendar edit** — `editConflicts` via the same store API.
- **Home-gap** — uses `ConflictLogic` for lived-day feasibility; `HomeGapViews` can hide duplicate conflict messaging when overlaps are already on screen (`hidesLivedConflicts`).

### Event matching (related)

`EventMatchLogic` is not conflict detection; it matches a UI row to an EventKit event despite travel padding (±60s or padded-block slop up to 4 hours) and recurring occurrence rules.

## Intended behavior

Overlapping timed windows show a conflict card. Adjacent appointments that only touch at an endpoint do not. Drive padding can widen the EventKit block; conflict checks in Review use the planned padded/drive windows so the user sees the real occupied time.

## Architecture

```mermaid
flowchart LR
  Plan[Planned start/end + drive blocks] --> CS[CalendarStore.conflicts]
  CS --> EK[EventKit range query]
  EK --> CL[ConflictLogic.overlaps]
  CL --> Card[CalendarConflict cards in Review / edit]
```

## Key files / types

| Symbol | File |
|---|---|
| `ConflictLogic`, `CalendarConflict`, `EventMatchLogic` | `Scedra/ConflictLogic.swift` |
| `CalendarStore.conflicts` | `Scedra/CalendarStore.swift` |
| Review conflict UI | `Scedra/ReviewView.swift` |
| Home-gap use | `Scedra/HomeGapLogic.swift`, `HomeGapViews.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Interval + optional exclude id | `[CalendarConflict]` |
| Non-empty conflicts on Confirm | Analytics `conflict_detected: true` (still allows save) |

## Dependencies

EventKit via `CalendarStore`. No network.

## State

Ephemeral `@State` arrays in Review / edit sheets (`conflicts`, `editConflicts`).

## Errors / edge cases

- All-day events are generally outside travel/home-gap paths; conflict query still depends on what EventKit returns for the range.
- Saving is **not** blocked by conflicts — the card is advisory.
- Write-only calendar access may limit what can be read for conflict detection.

## Privacy

Conflict card titles come from calendar events on device. Analytics only stores the boolean `conflict_detected`, not titles.

## Limitations

No automatic reschedule or “fix overlap” action. Multi-calendar visibility depends on EventKit access level.

## Testing

Overlap unit coverage via logic / home-gap / drive tests that assert touching vs overlapping windows.

## Future

Optional stronger Confirm gating would be a product change; today the design is warn-but-allow.
