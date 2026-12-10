# Proposed: richer permissions / feature analytics

**Status:** partially implemented — notifications wired; other permissions still proposed  
**See also:** [../analytics/events.md](../analytics/events.md), `AnalyticsManager.permissionResult`, `featureUsed`.

## Gap

`AnalyticsManager` already defines:

- Event `permission_result` with closed `access` tokens: `location`, `notifications`, `microphone`, `speech`, `camera`, `photos` (plus calendar-style tokens reused carefully).
- `feature_used` allowlist tokens: `capture_voice`, `capture_photo`, `capture_type`, `settings`, `drive_time`, `place_search` (in addition to tabs already fired).

Production call sites today:

- `calendar_permission_result` — wired from `CalendarStore.requestAccessAndLoad`.
- `feature_used` — `calendar_tab` / `tasks_tab` from `RootView`.
- `permissionResult(access: "notifications")` — `HomeGapNotifier` / `LeaveToNavigateNotifier.requestAuthorization`.
- Still missing: location / microphone / speech / camera / photos callers.

## Intended outcome

Measure permission grant/deny rates and feature entry points without sending private content, using the existing allowlist.

## Proposed approach

1. After each relevant auth prompt settles, call `AnalyticsManager.permissionResult(access:granted:)` with the closed token (dedupe already built-in).
   - Location: after `LocationProvider` authorization resolution.
   - Notifications: after home-gap / leave `requestAuthorization`.
   - Microphone / speech: after SpeechCapture permission checks.
   - Photos: after photo library access outcome if distinguishable from picker cancel.
2. Fire `featureUsed` at meaningful entry points already implied by the allowlist (e.g. starting voice/photo/type, opening Settings, starting drive-time calculation UI, starting place search) — avoid double-counting with richer events (`location_search_started`, `travel_time_calculation_started`, capture `scheduling_started`) or document which supersedes which.
3. Extend unit tests for new call wiring with stubs; keep sanitizer tests as source of truth for tokens.
4. No new event names unless added to `eventNames` + docs + tests together.

## Non-goals

- Recording denial reason free text.
- Session replay or screen autocapture.

## Risks

Over-firing on retries — rely on existing last-key dedupe; consider only transition edges (notDetermined → granted/denied).

## Acceptance

DEBUG capture lines show `permission_result` for location/notifications/mic after prompts; PostHog Activity shows closed tokens only; analytics tests remain green.
