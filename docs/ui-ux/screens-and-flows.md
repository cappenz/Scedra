# Screens and flows

## Purpose

Map major SwiftUI surfaces for onboarding, capture, review/confirm, calendar, tasks, settings, analytics consent, conflicts, and travel cards. Theme and navigation conventions live here.

## Theme (`Theme.swift` / `ScedraTheme`)

- Palettes: **Lavender** (default), **Blush**, **Sage**, **Midnight** (`ScedraThemeID`).
- Tokens: `purple`, `deepPurple`, `lavender`, `blush`, `mist`, `card`, `conflict`, `wash`, `swatch`.
- Background: diagonal `LinearGradient` blush → mist → wash.
- Cards: `scedraCard()` — continuous 28pt corner radius + soft shadow (stronger on Midnight).
- Headers: serif display (~30–34pt) via `ScedraScreenHeader` or inline greeting; Settings gear kept **out** of system toolbar (iOS 26 toolbar collapse issue noted in code).
- Midnight sets `.preferredColorScheme(.dark)`; other looks force light.
- Rebuild helper: `.scedraUsesSelectedTheme()` ids the view on theme change.
- Keyboard: `.scedraDismissesKeyboard` + window tap that ignores text fields.

**Intended vs current:** Product copy describes lavender-forward branding; all four looks are shipping. Some Settings/onboarding titles still use English `Text("…")` literals rather than `ScedraString`.

## Navigation structure

```mermaid
flowchart TB
  Root[RootView TabView]
  Root --> Capture[Capture ContentView]
  Root --> Calendar[CalendarTabView]
  Root --> Tasks[TasksTabView]
  Root -.-> Consent[sheet AnalyticsConsentView]
  Root -.-> Welcome[sheet OnboardingWelcomeView]
  Capture --> Review[Navigation push/sheet ReviewView]
  Capture --> Settings[sheet SettingsView]
  Calendar --> Settings
  Calendar --> Edit[Appointment edit / place picker]
  Tasks --> Editor[TaskEditorView]
  Consent --> Policy[sheet AnalyticsPolicyView]
```

Tint follows the selected palette’s `purple`. Locale environment = autoupdating current.

## Major screens and interactive states

Each surface below lists primary controls and expected **loading / success / empty / error** behavior for QA.

### Analytics consent (`AnalyticsConsentView`)

| Element | Behavior |
|---|---|
| Yes, allow | Writes allow + starts PostHog; dismisses sheet; cold `app_opened` |
| No thanks | Writes deny; dismisses; app continues offline for analytics |
| Privacy Policy | Presents `AnalyticsPolicyView` sheet |
| Swipe-down | `declineIfUndecided()` → deny if still undecided |

| State | What the user sees |
|---|---|
| Loading | Sheet presentation only (no network spinner) |
| Success | Sheet dismisses; Capture / welcome proceeds |
| Empty | N/A (binary choice) |
| Error | N/A for consent itself; PostHog failures are silent |

### Onboarding welcome + checklist

| Element | Behavior |
|---|---|
| Welcome Continue | Marks welcome step; shows checklist on Capture |
| Checklist Skip | `onboarding_step_skipped`; advances step |
| Set home / Add event / Add task | Deep-links Settings / Capture / Tasks; completes on real action |
| Coach pulses | Highlights live Capture controls during event step |

| State | What the user sees |
|---|---|
| Loading | Short “You're set” flash after completion |
| Success | Checklist collapses; coach ends |
| Empty | Checklist hidden when onboarding already done |
| Error | Home/event/task failures surface in those flows, not the card |

### Capture (`ContentView`)

| Element | Behavior |
|---|---|
| Greeting | Opens Settings |
| Mode picker | Voice / Photo / Type |
| Mic / camera / text field | Starts capture for the mode |
| Today row | Opens review/original; trash deletes with confirm |
| Pull to refresh | Resyncs calendar |

| State | What the user sees |
|---|---|
| Loading | Listening indicator; photo spinner; refresh progress |
| Success | Review push/sheet; brief saved banner after Confirm |
| Empty | Empty Today list until EventKit returns items |
| Error | Capture / permission / delete error copy under composer or Today |

### Review / Confirm (`ReviewView`)

| Element | Behavior |
|---|---|
| Draft fields | Edit title, time, place, travel, extras |
| Place options | Tap to select when Maps is ambiguous |
| Confirm | Writes EventKit; advances multi-draft index |
| Save without travel | Continues when travel prompt offers skip |

| State | What the user sees |
|---|---|
| Loading | Confirm spinner + status; travel calculating line |
| Success | Dismiss / next draft; appointment on Today |
| Empty | No place options until search returns |
| Error | Save / travel / place failure status; conflict cards (advisory) |

### Calendar (`CalendarTabView` + `DayTimelineView`)

| Element | Behavior |
|---|---|
| Day selector | Changes visible day |
| Appointment block | Details / edit |
| Navigate | Hands off to Maps when pins exist |
| Edit save | Conflict check then EventKit update |

| State | What the user sees |
|---|---|
| Loading | Timeline rebuild; drive refresh in background |
| Success | Blocks + leave-by / travel captions |
| Empty | Day with no appointments |
| Error | Edit/save errors; missing travel when Maps fails |

### Tasks (`TasksTabView` / `TaskEditorView`)

| Element | Behavior |
|---|---|
| Open / completed lists | Toggle completion |
| Editor fields | Duration, deadline, overlaps, place |
| Place-and-save | Lookup → optional chooser → schedule |

| State | What the user sees |
|---|---|
| Loading | Place search / schedule spinner |
| Success | Task appears in open list / calendar slot |
| Empty | Empty open or completed sections |
| Error | Place/schedule failure copy; overlap chips when blocked |

### Settings (`SettingsView`)

| Element | Behavior |
|---|---|
| Look swatches | Switches `ScedraThemeID` |
| Move / buffers / home | Persist preferences |
| Privacy toggle | Analytics allow/deny + queue discard on off |
| Copy analytics ID | Pasteboard; no forced PostHog setup |
| Reopen onboarding | Reseeds checklist |

| State | What the user sees |
|---|---|
| Loading | Brief copy-ID status when present |
| Success | Toggle / field persistence; theme rebuild |
| Empty | Home / profile fields blank until set |
| Error | Address/place save failures inline |

### Conflict cards

Review and edit sheets list overlapping `CalendarConflict` rows (advisory, orange `ScedraTheme.conflict`). Touching endpoints do not qualify. No separate loading state — absence means no overlap.

### Travel / home-gap cards

| State | What the user sees |
|---|---|
| Loading | Travel calculating on Review |
| Success | Leave-by captions; Don’t-go-home / Navigate actions when pins exist |
| Empty | No card when gap policy does not apply |
| Error | Travel timeout / no-route messaging; cards omit Navigate without pins |

## Workflow summaries

| Flow | Steps |
|---|---|
| First launch | Consent → Welcome → Checklist → real home/event/task |
| Capture → calendar | Mode → text → Review edit → Confirm → EventKit |
| Place ambiguity | Options list → tap option → travel refresh |
| Leave reminder | Local notification at leave-by → Maps action |
| Task place | Editor → auto slot → EventKit task event |

## Accessibility notes

- 44pt minimum targets on header gear.
- Checklist exposes progress as accessibility value.
- Theme swatches use selection traits.
- Analytics copy status uses `.updatesFrequently` when present.
- Prefer system Dynamic Type via `.body` / `.subheadline`; display titles are fixed serif sizes (tradeoff for brand).

## States to handle in QA

Permission denied banners; empty Today; saving / calculating travel; travel timeout; place chooser; conflict present; onboarding coach phases; Midnight contrast; phone language chrome; consent allow/deny; analytics off mid-session.

## Related

Architecture: [../architecture/overview.md](../architecture/overview.md) · Subsystems under [../subsystems/](../subsystems/).
