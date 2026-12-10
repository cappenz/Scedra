# Analytics event reference

Source of truth: `Scedra/AnalyticsManager.swift`. Only names in `eventNames` can leave the device. Properties must survive `sanitized` / `outgoingProperties` allowlists.

## Consent and gating

| Concept | Behavior |
|---|---|
| Default | Off until explicit allow (`needsPrompt` when choice empty and consent unset) |
| Allow | `setEnabled(true)` → start SDK, opt-in, `ensureSession()`, flush; `app_opened(kind: "cold")` |
| Deny / swipe-down | `setEnabled(false)` → optOut if started; discard queued event folders |
| Capture gate | `shouldCapture` requires `isEnabled && didStart` |
| Settings | Toggle writes the same keys; copy installation id without forcing setup |

Keys: `scedra.analytics.enabled`, `scedra.analytics.choice`, `scedra.analytics.first_event_created`, `scedra.analytics.has_opened`.

## SDK configuration (privacy-relevant)

- Host: `https://us.i.posthog.com`
- Project token: public client token in `AnalyticsManager.projectToken` (**not** a secret API key)
- Session replay: **off**
- Autocapture lifecycle / screens / element interactions: **off**
- Swizzling: **off** → call `ensureSession()` / `startSession()` so Sessions work
- `flushAt = 1`, `disableGeoIp = true`, beforeSend sets `$geoip_disable = true`
- DEBUG: `config.debug = true` + `Logger` category `analytics`

## Sessions vs Activity (`$session_id`)

PostHog attaches `$session_id` (and `$window_id`) on capture. The sanitizer **must preserve** those keys in `outgoingProperties`. Stripping them leaves events visible in **Activity** but empty **Sessions**. After setup and when the scene becomes active, `ensureSession()` starts a session if missing. Do not add beforeSend logic that drops `sessionKeys`.

## Device fields allowed through

`$os`, `$os_name`, `$os_version`, `$app_version`, `$app_build`, `$device_type` — only short bounded strings (≤64, no `@`, no newlines). Phone name / hardware model are **not** in `deviceKeys`.

## Closed property tokens

| Key | Allowed values (else fallback) |
|---|---|
| `input_method` | `voice`, `photo`, `type`, `other` → fallback `other` |
| `mode` | `drive`, `transit`, `walk` → `unknown` |
| `error_category` | `calendar_access`, `no_calendar`, `missing_time`, `save_failed`, `delete_failed`, `travel_blocks`, `unknown`, `unreadable`, `cancelled`, `no_match`, `invalid`, `no_route`, `timeout`, `no_text` |
| `access` | `full`, `write_only`, `denied`, `unknown`, `location`, `notifications`, `microphone`, `speech`, `camera`, `photos` |
| `kind` | `schedule_parse`, `photo_text` → `unknown` |
| `step` | `home`, `event`, `task`, `welcome` → `home` |
| `launch_kind` | `cold`, `warm` |
| `feature` | `capture_voice`, `capture_photo`, `capture_type`, `calendar_tab`, `tasks_tab`, `settings`, `drive_time`, `place_search` |
| Booleans | `success`, `travel_requested`, `conflict_detected`, `found`, `multiple_options`, `auto_selected`, `granted`, `is_returning`, `is_first` |
| Ints | `duration_ms` ≥ 0; `options_count` clamped 0…5 |
| Always set | `environment` = `development` (DEBUG) or `production` |

Never sent: titles, queries, transcripts, coordinates, emails, `$set` / `$set_once` freeform profiles from app code.

---

## Event catalog

### App / onboarding

| Event | Properties | When |
|---|---|---|
| `app_opened` | `launch_kind`, `is_returning` | Cold after allow / warm on scene active (2s debounce) |
| `onboarding_started` | — | First new-user seed |
| `onboarding_completed` | — | All three checklist steps done |
| `onboarding_step_completed` | `step` | Real completion (incl. `welcome`) |
| `onboarding_step_skipped` | `step` | Skip on checklist |

### Permissions

| Event | Properties | When |
|---|---|---|
| `calendar_permission_result` | `access`, `granted` | After `requestAccessAndLoad` (deduped) |
| `permission_result` | `access`, `granted` | Notifications auth (`HomeGapNotifier` / `LeaveToNavigateNotifier`); other `access` tokens reserved |

### Scheduling / events

| Event | Properties | When |
|---|---|---|
| `scheduling_started` | `input_method` | Capture parse begins |
| `scheduling_completed` | `input_method`, `duration_ms`, `travel_requested`, `conflict_detected`, `success: true` | Confirm success |
| `scheduling_failed` | `input_method`, `duration_ms`, `error_category`, `success: false` | Confirm / parse failure |
| `event_created` | `input_method`, `travel_requested`, `is_first` | EventKit appointment commit |
| `first_event_created` | `input_method`, `travel_requested` | First ever Confirm on install |
| `event_edited` | — | Appointment edit save |
| `event_deleted` | — | Delete path |

`schedulingCategory(for:)` maps `CalendarStoreError` → error_category tokens.

### Location search

| Event | Properties | When |
|---|---|---|
| `location_search_started` | — | `PlaceResolver.lookup` (track) |
| `location_search_completed` | `found`, `multiple_options`, `options_count`, `duration_ms`, `auto_selected`, `success` | Lookup finished with hits |
| `location_search_failed` | `error_category`, `duration_ms`, `success: false` | `no_match` / `cancelled` / … |
| `location_options_presented` | `options_count` | Chooser shown (Review / task / calendar) |
| `location_option_selected` | — | User picks an option |

### Travel

| Event | Properties | When |
|---|---|---|
| `travel_time_calculation_started` | `mode` | Maps ETA start |
| `travel_time_calculation_completed` | `mode`, `duration_ms`, `success` | ETA ok |
| `travel_time_calculation_failed` | `mode`, `error_category`, `duration_ms`, `success: false` | ETA fail |
| `drive_time_added` | `mode` | After save when travel written |

### Tasks / features / “AI” processing

| Event | Properties | When |
|---|---|---|
| `task_created` / `task_viewed` / `task_completed` / `task_deleted` | — | Repository / tab |
| `feature_used` | `feature` | Today: `calendar_tab`, `tasks_tab` on tab change (other tokens reserved) |
| `ai_processing_started` | `kind` | `schedule_parse` or `photo_text` |
| `ai_processing_completed` | `kind`, `duration_ms`, `success` | Parse/OCR success |
| `ai_processing_failed` | `kind`, `error_category`, `duration_ms`, `success: false` | Parse/OCR failure |

“AI” here means on-device parse/OCR timing — not a cloud model.

---

## DEBUG logging

`#if DEBUG` → `log.debug` via `diagnose(_:)`. Useful breadcrumbs: SDK started, capture lines with sanitized props, debounce, startSession. Not present in Release builds.

## Verification steps

1. Reset consent: delete app or clear `scedra.analytics.*` keys.
2. Launch → consent sheet → **Yes, allow**.
3. DEBUG console: `sdk started`, `capture app_opened`, session start.
4. Capture → Confirm; confirm `scheduling_*` / `event_created` in console and PostHog Activity.
5. In PostHog, open **Sessions** — events should share a `$session_id` (if Activity has events but Sessions is empty, sanitizer is stripping session keys).
6. Settings → turn off analytics → confirm no further captures; queue folders discarded.
7. Unit: `ScedraAnalyticsTests` (allowlist, session key preservation, free-text rejection).
8. Keep `SCEDRA_LIVE_POSTHOG` unset for automated tests.

## Related

Subsystem: [../subsystems/analytics-posthog.md](../subsystems/analytics-posthog.md) · Policy: [../../privacy.html](../../privacy.html)
