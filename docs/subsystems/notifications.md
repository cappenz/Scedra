# Notifications

## Purpose

Local reminders only: leave-now banners that open Maps, and don’t-go-home / take-transit suggestions. Not always-on listening, not Live Activities, not push from a Scedra server.

## Current implementation

### Leave to navigate (`LeaveToNavigateNotifier`)

- Category `scedra.leave.navigate` with actions Google Maps / Waze (registered at launch).
- Drafts from today’s items with a future leave-by and a valid pin; skips all-day and “go home” drive siblings.
- Fire time: drive siblings at block start; appointments from leave-by line / padded start / drive minutes + buffer.
- `NotificationRouter` (UNUserNotificationCenterDelegate) opens Maps via `LeaveToNavigateNotifier.openMaps` / `MapsHandoff`.

### Home gap (`HomeGapNotifier`)

- Prefix `scedra.homegap.`
- Only schedules `stayOut` and `takeTransit` suggestions (not go-home / overlap-only).
- Body may include standing “Bring:” items from Settings.
- Fire: suggestion `notifyAt` (logic: ~15 minutes before first appointment ends).

### Planner orchestration (`HomeGapNotificationPlanner`)

On refresh: drive backfill first → home-gap suggestions → `LeaveToNavigatePlanner.refresh`. Called from calendar reload paths so Maps quota favors drive siblings.

Authorization: `requestAuthorization(options: [.alert, .sound])` deferred from `RootView` cold start after first paint / consent path.

## Intended behavior

Remind at leave-by, not at appointment start. Don’t-go-home cards can also notify. Declining notification permission leaves on-screen cards working.

## Architecture

```mermaid
flowchart TB
  CS[CalendarStore reload / app active] --> Planner[HomeGapNotificationPlanner.refresh]
  Planner --> Drives[CalendarTravelBackfill]
  Planner --> HG[HomeGapRouter suggestions]
  Planner --> Leave[LeaveToNavigatePlanner]
  HG --> HGN[HomeGapNotifier.reschedule]
  Leave --> LTN[LeaveToNavigateNotifier.reschedule]
  Tap[User taps leave action] --> Router[NotificationRouter]
  Router --> Maps[MapsHandoff Google / Waze / Apple]
```

## Key files / types

| Symbol | File |
|---|---|
| `LeaveToNavigateNotifier`, `LeaveToNavigateDraft`, `LeaveToNavigatePlanner`, `NotificationRouter` | `Scedra/LeaveToNavigate.swift` |
| `HomeGapNotifier`, `HomeGapNotificationPlanner` | `Scedra/HomeGapNotifier.swift` |
| `HomeGapSuggestion` | `Scedra/HomeGapLogic.swift` |
| `MapsHandoff` | `Scedra/MapsHandoff.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| `[TodayItem]` + buffer/mode | Pending `UNNotificationRequest`s |
| `[HomeGapSuggestion]` | Home-gap pending requests |
| Notification action | Open external maps URL / app |

Identifiers: `scedra.leave.` + occurrence/drive id; `scedra.homegap.` + suggestion id.

## Dependencies

UserNotifications, CoreLocation (pins), calendar travel notes, UserProfile buffers / standing bring list. URL schemes `comgooglemaps` / `waze` declared in `Scedra-Info.plist`.

## State

System pending notification center (replaced on each reschedule for Scedra prefixes). No Scedra push token store.

## Errors / edge cases

- Auth denied → `try?` swallows; silent no-op for scheduling.
- Past fire dates skipped.
- Stale leave ids removed when appointments disappear.
- Go-home drive titles suppressed from leave banners (localized prefixes included).

## Privacy

Notification title/body can include destination names and bring-list items. UserInfo may carry lat/lng for Maps actions. These stay on-device as local notifications.

## Limitations

No rich notification images. No server-side scheduling. Notification auth outcomes emit `permission_result` (`access: notifications`) when consent allows analytics.

## Testing

`ScedraCoverageDriveLeaveTests` and leave-by pure helpers; notification center usually not asserted end-to-end on simulator CI.

## Future

Wire `AnalyticsManager.permissionResult(access: "notifications", …)` after auth prompts ([../future/richer-permissions-analytics.md](../future/richer-permissions-analytics.md)).
