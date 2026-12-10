# Persistence

## Purpose

Keep local preferences, tasks, onboarding, remembered places, and original capture artifacts on device. There is no Scedra cloud database.

## Current implementation

Primarily **UserDefaults** (+ Application Support files for images and PostHog SDK storage).

### Keys / stores (non-exhaustive but primary)

| Key / API | Content |
|---|---|
| `scedra.tasks` | JSON `[ScedraTask]` via `UserDefaultsTaskStore` |
| `scedra.onboarding` | JSON `OnboardingProgress` |
| `scedra.theme` | `ScedraThemeID` raw value |
| `scedra.profileName` | Greeting name |
| `scedra.homeAddress` | Home address string (`PlaceResolver.homeAddressKey`) |
| `scedra.homeGapMinutes` / `scedra.workOutGapMinutes` | Leave buffer / min home minutes |
| `scedra.travelMode` / `scedra.walkMinutes` / `scedra.searchFrom` | Travel prefs |
| `scedra.driveTimePlacement` | Part of event vs separate |
| `scedra.standingBring` | Bring-list text |
| `scedra.placeMemory` (+ choices map) | `PlaceMemory` remembered pins |
| `scedra.analytics.*` | Consent, choice, first event, has opened |
| `scedra.lastKnownLatitude/Longitude/Timestamp` | Search origin cache (≤ 7 days) |
| Profile details | `ProfileDetailsStore` (named saved places) |
| Original text map | `OriginalTextStore` — event id → text (+ image URL) |
| Original images | `OriginalImageStore` — files on disk, mapped from UserDefaults |
| Travel estimate cache | Helpers inside `TravelEstimator` (defaults-backed) |
| PostHog queue | Application Support `/bundleId/projectToken/` |

EventKit itself persists calendar events (and syncs via the user’s calendar accounts).

## Intended behavior

Tasks and prefs survive relaunch. Original wording/photo remain viewable after Confirm even if local maps are cleared (notes also embed `Original:`). Completed tasks drop ~24h after completion. Clearing analytics opt-out deletes unsent PostHog queue folders.

## Architecture

```mermaid
flowchart LR
  UI[SwiftUI @AppStorage / stores] --> UD[UserDefaults]
  Confirm[CalendarStore.save] --> EK[EventKit]
  Confirm --> OT[OriginalTextStore]
  Confirm --> PM[PlaceMemory]
  Photo[Photo capture] --> OI[OriginalImageStore files]
  OI --> OT
  Analytics[AnalyticsManager] --> PH[(PostHog local queue)]
```

## Key files / types

| Symbol | File |
|---|---|
| `UserDefaultsTaskStore` | `Scedra/Tasks/TaskStore.swift` |
| `UserDefaultsOnboardingStore` | `Scedra/OnboardingStore.swift` |
| `PlaceMemory` | `Scedra/PlaceMemory.swift` |
| `OriginalTextStore`, `EventNotes` | `Scedra/OriginalTextStore.swift` |
| `OriginalImageStore` | `Scedra/OriginalImageStore.swift` |
| `UserProfile`, `PlaceSearchFrom` | `Scedra/UserProfile.swift` |
| `ProfileDetailsStore` | `Scedra/ProfileDetails.swift` |
| `LocationProvider` persist | `Scedra/LocationProvider.swift` |
| `ScedraThemeStore` | `Scedra/Theme.swift` |

## Inputs / outputs

Codable encode/decode for tasks and onboarding; string/int prefs via `@AppStorage`; binary image files for photo originals.

## Dependencies

Foundation FileManager / UserDefaults; EventKit for calendar truth; PostHog SDK for its own directory layout.

## State

All local. No multi-device Scedra sync beyond whatever EventKit/iCloud Calendar already does for saved events.

## Errors / edge cases

- Corrupt JSON → empty tasks / fresh onboarding progress.
- Remembered places require a real pin; failed pins are not stored.
- Write-only calendar cannot always re-fetch; retained `EKEvent` objects bridge delete.

## Privacy

Local data includes home address, last-known location, tasks, originals. Deleting the app removes Scedra containers; calendar copies may remain in the calendar account / backups (see `privacy.html`).

## Limitations

`TaskStore` comments note SwiftData as a possible future adopter. UserDefaults is not ideal for large binaries — images already use the file system.

## Testing

Memory stores and suite-named UserDefaults in unit tests; avoid polluting `.standard` where tests inject suites (analytics, onboarding).

## Future

SwiftData migration for tasks if needed; keep protocol boundaries (`TaskStore`, `OnboardingStore`).
