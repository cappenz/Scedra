# Analytics (PostHog)

## Purpose

Optional product analytics to learn which features succeed or fail, without sending appointment content. Full event catalog: [../analytics/events.md](../analytics/events.md).

## Current implementation

`AnalyticsManager` is a static facade over `PostHogSDK`:

- Consent keys: `scedra.analytics.enabled`, `scedra.analytics.choice` (`allow`/`deny`), plus first-event / has-opened flags.
- Public project token + US host `https://us.i.posthog.com` (token is a **client** project token, not a secret).
- Starts only when enabled; `persistOptOut = false` so Settings owns consent across launches.
- Autocapture off: no lifecycle autocapture, screen views, element interactions, surveys, feature-flag preload; **session replay false**; swizzling disabled.
- `flushAt = 1` for prompt visibility; `disableGeoIp = true` on config; beforeSend forces `$geoip_disable = true` and allowlists events/properties.
- `ensureSession()` / `startSession()` so `$session_id` exists while swizzling is off — required for PostHog **Sessions** (see events doc).
- DEBUG: `config.debug = true` and `Logger` diagnose lines under subsystem `appenz.Scedra` category `analytics`.

UI: `AnalyticsConsentView` / `AnalyticsPolicyView`; Settings Privacy toggle + Copy analytics ID (`existingInstallationIdentifier()`).

## Intended behavior

Off until explicit Yes. Dismiss = No. Toggle off opts out and discards queued on-device PostHog folders. App keeps working either way. No `identify`, no names/emails/places/transcripts/coordinates.

## Architecture

```mermaid
flowchart TB
  UI[Consent sheet / Settings toggle] --> AM[AnalyticsManager.setEnabled]
  AM -->|allow| Start[PostHogSDK.setup]
  AM -->|deny| OptOut[optOut + discard queue]
  Callers[ContentView Review CalendarStore Tasks Places Travel] --> Capture[capture eventNames only]
  Capture --> Before[beforeSend sanitizer]
  Before --> PH[us.i.posthog.com]
```

## Key files / types

| Symbol | File |
|---|---|
| `AnalyticsManager` | `Scedra/AnalyticsManager.swift` |
| `AnalyticsConsentView`, `AnalyticsPolicyView` | `Scedra/AnalyticsConsentView.swift` |
| Settings privacy card | `Scedra/SettingsView.swift` |
| Tests | `ScedraTests/ScedraAnalyticsTests.swift`, `ScedraCoverageAnalyticsSurfaceTests.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Allow / deny | UserDefaults + SDK opt-in/out |
| Domain hooks | Allowlisted events with closed property tokens |
| Copy ID | Installation distinct/anonymous id from SDK storage |

## Dependencies

PostHog iOS SDK (`@_spi(PostHogInternal)` used where needed), os.Logger, UserDefaults. Tests inject `defaults`, `sessionConfiguration`, `applySDKConsent`.

## State

Process-local: `didStart`, scheduling timer/method, debounced app open, onboarding note flags, last permission keys. Durable: consent/choice/first-event/has-opened in UserDefaults; PostHog queue under Application Support `/<bundle>/<token>/`.

## Errors / edge cases

- Unlisted event names dropped in beforeSend.
- Free-text property values coerced to fallback tokens (`unknown`, `other`, …).
- `app_opened` debounced (<2s) so cold + warm opens are not double-counted in the same second.
- `permission_result` is emitted for **notifications** from `HomeGapNotifier` / `LeaveToNavigateNotifier`; other `access` tokens are reserved (see [../future/richer-permissions-analytics.md](../future/richer-permissions-analytics.md)).
- Many `feature_used` allowlist tokens are unused beyond `calendar_tab` / `tasks_tab`.

## Privacy

Matches in-app policy and `privacy.html`: usage + basic device fields (`$os`, `$os_name`, `$os_version`, `$app_version`, `$app_build`, `$device_type`). Installation id is not a name but is not fully anonymous. Deletion: copy ID → email charlotte@appenzeller.net.

**App Store / PrivacyInfo gap (current vs intended):** `PrivacyInfo.xcprivacy` still has an empty `NSPrivacyCollectedDataTypes` array and `NSPrivacyTracking` false. That matches “not used for tracking ads,” but App Store Connect privacy disclosures should still list optional Product Interaction / Device ID-style analytics collected only after consent and linked to the user’s install via PostHog’s installation identifier. Update Connect labels (and consider declaring matching collected-data entries in the privacy manifest) before the next App Store release that ships PostHog — see [permissions-privacy.md](permissions-privacy.md). `privacy.html` already describes PostHog; no policy rewrite is required for `$session_id` / `$window_id` preservation (session grouping only; no new personal content).

## Limitations

Sessions require preserving `$session_id` / `$window_id` in `outgoingProperties`. Person profiles config is `.always` at SDK level but payload sanitizer drops `$set` / free text. Live PostHog should stay off in tests (`SCEDRA_LIVE_POSTHOG` unset).

## Testing

Sanitizer allowlist, consent gating, session key preservation, closed-set tokenization — see analytics tests. Do not hit the network in unit tests.

## Future

Wire richer permission / feature_used coverage ([../future/richer-permissions-analytics.md](../future/richer-permissions-analytics.md)).
