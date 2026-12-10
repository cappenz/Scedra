# Application lifecycle

## Purpose

Boot the SwiftUI app, bind language and notification routing, present consent / onboarding before stacking system permission sheets, and refresh analytics sessions and task place retries when the scene becomes active.

## Current implementation

- `ScedraApp` (`@main`) applies `ScedraLocale.followPhoneLanguage()` in `init` and again in `ScedraAppDelegate.application(_:didFinishLaunchingWithOptions:)`.
- Delegate sets `UNUserNotificationCenter.current().delegate = NotificationRouter.shared` and registers the leave-to-navigate category via `LeaveToNavigateNotifier.registerCategory()`.
- `RootView` hosts a three-tab `TabView` (Capture, Calendar, Tasks), owns `CalendarStore` / `TaskRepository` / `OnboardingGuide`, and presents analytics consent then welcome sheets.
- Cold-start `.task`: `AnalyticsManager.startIfAllowed()`, `appOpened(kind: "cold")`, `calendar.requestAccessAndLoad()`, `onboarding.seedIfNeeded(...)`, then deferred notification authorization for home-gap and leave-to-navigate.
- Scene `.active` → `AnalyticsManager.appOpened(kind: "warm")` and task place retry.

## Intended behavior

First paint should not be blocked behind stacked system dialogs. Analytics consent (if needed) precedes welcome. Calendar access is requested early so Today can load; mic / speech / camera / location are requested when the user uses those features. Leave / home-gap notification prompts are deferred after first paint.

## Architecture

```mermaid
flowchart TD
  Launch[Process launch] --> AppInit[ScedraApp.init locale]
  Launch --> Delegate[ScedraAppDelegate didFinishLaunching]
  Delegate --> Notif[NotificationRouter + leave category]
  AppInit --> Root[RootView]
  Root --> Consent{needs analytics prompt?}
  Consent -->|yes| Sheet[AnalyticsConsentView]
  Consent -->|no| Welcome{showsWelcome?}
  Sheet --> Welcome
  Welcome -->|yes| WelcomeSheet[OnboardingWelcomeView]
  Welcome -->|no| Tabs[TabView]
  Root --> TaskCold[.task cold start]
  TaskCold --> Analytics[startIfAllowed + app_opened cold]
  TaskCold --> CalAccess[requestAccessAndLoad]
  TaskCold --> Seed[onboarding.seedIfNeeded]
  TaskCold --> Deferred[HomeGap + Leave auth async]
```

## Key files / types

| Symbol | File |
|---|---|
| `ScedraApp`, `ScedraAppDelegate` | `Scedra/ScedraApp.swift` |
| `RootView`, `RootTab` | `Scedra/ContentView.swift` |
| `NotificationRouter` | `Scedra/LeaveToNavigate.swift` |
| `ScedraLocale` | `Scedra/ScedraLocale.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Launch / scene active | Locale follow; optional PostHog start; `app_opened` |
| First launch state (home, events, tasks) | Onboarding seed or skip for existing users |
| User analytics choice | Consent sheet dismissed; SDK opt-in/out |

## Dependencies

SwiftUI, UserNotifications, UserDefaults (`@AppStorage` theme / home / analytics choice), `CalendarStore`, `TaskRepository`, `OnboardingGuide`, `AnalyticsManager`.

## State

- Tab selection (`RootTab`)
- Theme via `ScedraThemeStore.key`
- Analytics choice via `AnalyticsManager.choiceKey`
- Home address via `PlaceResolver.homeAddressKey` (syncs onboarding home step)

## Errors / edge cases

- Swipe-dismiss on analytics sheet calls `declineIfUndecided()` → deny.
- Welcome sheet is interactive-dismiss disabled; continue acknowledges welcome.
- DEBUG launch args can seed `DriveChainDemo` / `TimelineAccuracyDemo` and jump to Calendar.

## Privacy

No network at launch except PostHog when already allowed. Notification auth is requested later and may include destination names in local notification copy when leave/home-gap fire.

## Limitations

- Notification auth (deferred after first paint) emits `permission_result` when the user answers; location / mic / speech / camera / photos analytics wiring is still incomplete ([../future/richer-permissions-analytics.md](../future/richer-permissions-analytics.md)).
- Camera usage description is not listed in `INFOPLIST_KEY_*` today; photo path uses the photo library picker (`NSPhotoLibraryUsageDescription`).

## Testing

Root composition and consent gating are covered indirectly by analytics / onboarding / hosting coverage tests under `ScedraTests/`. Prefer isolating stores with memory / suite UserDefaults.

## Future

Keep cold-start sheet ordering stable as new prompts are added. Optional richer permission analytics when wiring location / mic outcomes.
