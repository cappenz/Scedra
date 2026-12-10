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

## Major screens

### Analytics consent

- `AnalyticsConsentView` — medium/large detent; Yes allow / No thanks; Privacy Policy sheet.
- Swipe-down → `declineIfUndecided()`.
- Appears when `choiceKey` empty and `needsPrompt`.

### Onboarding welcome + checklist

- Welcome: medium detent, Continue, dismiss disabled.
- Checklist card on Capture: Set home / Add an event / Add a task with Skip + action buttons; “You're set” flash.
- Event coach pulses real Capture controls (`OnboardingCoach` / walkthrough phases).

### Capture (`ContentView`)

- Greeting button opens Settings (`Hi` / `Hi, {name}`).
- Mode picker: Voice / Photo / Type.
- Composer card + Today list (pull to refresh resyncs calendar).
- States: listening, photo spinner, capture errors, saved banner, delete confirmation / delete errors under Today.
- Accessibility: settings greeting label; checklist containment labels.

### Review / Confirm (`ReviewView`)

- Editable draft fields: title, date/time, place, travel mode, extras, details.
- Place options list when Maps is ambiguous; travel line / leave-by; conflict cards; home-gap related messaging where wired.
- Confirm CTA with saving spinner + status text; travel prompt (“save without travel”).
- Multi-draft index advances after each successful save.

### Calendar (`CalendarTabView` + `DayTimelineView`)

- Day selection, timeline layout (`DayTimelineLayout`), appointment details, edit save, drive/travel display, Navigate handoff.
- Conflict checks on edit.
- Travel / leave-by captions from notes (`TodayItem` helpers).

### Tasks (`TasksTabView` / `TaskEditorView`)

- Open vs completed lists; editor for duration, deadline, overlaps, place lookup, place-and-save.
- Onboarding can deep-link pending create.

### Settings (`SettingsView`)

Cards: Mini profile + Look swatches; Move (travel mode / walk / drive placement); Between stops (buffers); Home address; Profile details / saved places; Privacy (analytics toggle, copy ID); Reopen onboarding entry.

### Conflict cards

Review and edit sheets list overlapping `CalendarConflict` rows (advisory, orange `ScedraTheme.conflict` accent in palette). Touching endpoints do not qualify.

### Travel / home-gap cards

- Review travel summary + leave-by.
- Timeline / Today show leave-by and appointment captions.
- `HomeGapViews` — Don’t go home / transit / cannot-be-lived cards with Navigate actions when pins exist.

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

Permission denied banners; empty Today; saving / calculating travel; travel timeout; place chooser; conflict present; onboarding coach phases; Midnight contrast; phone language chrome.

## Related

Architecture: [../architecture/overview.md](../architecture/overview.md) · Subsystems under [../subsystems/](../subsystems/).
