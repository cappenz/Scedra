# Travel time

## Purpose

Estimate drive / transit / walk time with Apple Maps, show leave-by, and write travel onto the calendar as padded blocks or separate “Drive …” sibling events. Advise when a stop at home between appointments does not fit (“Don’t go home”).

## Current implementation

### Estimate (`TravelEstimator`)

- Builds `TravelEstimate` (minutes, mode, buffer, leaveBy, optional return minutes, fromHome).
- Leave-by = arrival target − Maps minutes − leaving-home buffer − extra-before.
- Clamps Maps seconds into 1…240 minutes; zero / absurd durations are not guessed as 60.
- Review estimate is read-only relative to the draft (does not mutate it); Confirm applies a plan.

### Placement (`DriveTimeLogic`)

- Settings: `DriveTimePlacement.partOfEvent` vs `.separateEvent` (default separate).
- New Scedra events honor placement; **existing** Apple Calendar events always get separate siblings and never have original start/end rewritten.
- Legs: inbound / onward / between with `For:` / `Leg:` / `Scedra drive` markers in notes.

### Day chain (`DriveChainLogic`)

- Whole-day reconcile: fromHome, between, toHome.
- Large gap (≥ 90 minutes) treated as go-home territory; between requested when home round-trip does not fit or gap is tight.
- Preserves last-good siblings when a Maps pass throttles; known bug when partial Maps results delete a good between-leg ([../future/zero-gap-drive-replan.md](../future/zero-gap-drive-replan.md)).

### Home gap (`HomeGapLogic` / `HomeGapRouter` / `HomeGapViews`)

- Compares A→Home→B vs A→B (and transit alternatives).
- Kinds: `goHome`, `stayOut`, `takeTransit`, `cannotBeLived`.
- Cards + optional notifications (see [notifications.md](notifications.md)).

### Backfill

`CalendarTravelBackfill` refreshes travel notes / siblings for visible days without inventing appointments.

### Navigation handoff

`MapsHandoff` opens Apple Maps / Google Maps / Waze to a pin. Leave notifications use Google/Waze actions via `NotificationRouter`.

## Intended behavior

Official appointment time stays the appointment. Leave-by is when to go. Travel cards advise; they do not silently move events. Missing Maps data should omit travel rather than invent hours.

## Architecture

```mermaid
flowchart TB
  Draft[DraftEvent / TodayItem] --> TE[TravelEstimator MKDirections]
  TE --> Plan[DriveTimeLogic.plan]
  Plan --> CS[CalendarStore write / reconcile]
  Day[Day stops] --> Chain[DriveChainLogic]
  Chain --> Maps[MKDirections capped]
  Chain --> CS
  Day --> HG[HomeGapRouter]
  HG --> Cards[HomeGapViews]
  HG --> Notif[HomeGapNotifier]
```

## Key files / types

| Symbol | File |
|---|---|
| `TravelEstimator`, `TravelEstimate` | `Scedra/TravelEstimator.swift` |
| `TravelMode`, buffers / keys | `Scedra/UserProfile.swift` |
| `DriveTimeLogic`, `DriveTimePlacement` | `Scedra/DriveTimeLogic.swift` |
| `DriveChainLogic`, `DriveRefreshScheduler` | `Scedra/DriveChainLogic.swift` |
| `HomeGapLogic`, `HomeGapSuggestion` | `Scedra/HomeGapLogic.swift` |
| `HomeGapRouter`, `HomeGapViews` | `Scedra/HomeGapRouter.swift`, `HomeGapViews.swift` |
| `CalendarTravelBackfill` | `Scedra/CalendarTravelBackfill.swift` |
| `MapsHandoff` | `Scedra/MapsHandoff.swift` |
| `NearbyTransit` | `Scedra/NearbyTransit.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Origin (home / GPS) + destination pin + mode | `TravelEstimate` or failure message |
| Official window + estimate + placement | `DriveTimePlan` / sibling events |
| Consecutive stops + Maps minutes | Home-gap suggestions |

Settings: home address, home gap buffer (default 5), minimum home minutes (default 20), travel mode, walk minutes, search-from, drive placement.

## Dependencies

MapKit (`MKDirections`, `MKLocalSearch` via places), CoreLocation, EventKit notes, PlaceResolver / LocationProvider, Analytics (`travel_time_calculation_*`, `drive_time_added`).

## State

In-flight route signatures in Review; drive reconcile queues / `isApplyingDriveChain` in `CalendarStore`; travel estimate cache helpers inside `TravelEstimator` (UserDefaults-backed where present).

## Errors / edge cases

- No home / no pin / no route → user-visible “no drive time” strings; Confirm can proceed without travel.
- Transit requested but unavailable → may fall back to driving with `fellBackToDriving`.
- Return leg never copies outbound minutes as a guess (`returnMinutes` only when routed).
- Zero-gap replan can drop a valid A→B sibling when home minutes arrive first (known high-severity failure).

## Privacy

Maps receives search text and coordinates needed for routes. Leave notification payloads can include destination coordinates for Maps actions. PostHog gets mode + duration + closed error categories only.

## Limitations

MKDirections concurrency is gated to avoid quota pile-ups (drives before home-gap). Simulator location must be set for live GPS origins.

## Testing

`ScedraDriveTimeTests`, `ScedraDriveChainStoreTests`, `ScedraHomeGapTests`, `ScedraCoverageDriveLeaveTests`, pure `minutesFromExpectedTravelTime` tests.

## Future

Gate large-gap home-leg fallthrough when `shouldRequestBetween` still requires A→B; see future doc.
