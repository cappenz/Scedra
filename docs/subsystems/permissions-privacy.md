# Permissions and privacy

## Purpose

Request only the access each feature needs, document it for App Store / users, and keep optional analytics tightly scoped. Public policy: repo-root `privacy.html` (also summarized in `AnalyticsPolicyView` / Settings).

## Current implementation

### Usage descriptions (Xcode build settings)

From `Scedra.xcodeproj/project.pbxproj` `INFOPLIST_KEY_*`:

| Key | Purpose text (summary) |
|---|---|
| `NSCalendarsFullAccessUsageDescription` / `NSCalendarsUsageDescription` | Read Today/Calendar, overlaps, save/delete confirmed appointments |
| `NSCalendarsWriteOnlyAccessUsageDescription` | Save confirmed appointments |
| `NSLocationWhenInUseUsageDescription` | Closest place match for named POIs |
| `NSMicrophoneUsageDescription` | Speak an appointment |
| `NSSpeechRecognitionUsageDescription` | Speech → text draft |
| `NSPhotoLibraryUsageDescription` | Read chosen photo for appointment text |

`Scedra-Info.plist` also sets bundle id `appenz.Scedra`, localizations en/es/fr/de, and `LSApplicationQueriesSchemes` for Google Maps / Waze.

### When prompts appear

| Permission | Trigger |
|---|---|
| Calendar | `CalendarStore.requestAccessAndLoad` on cold start |
| Notifications | Deferred after first paint (`HomeGapNotifier` / `LeaveToNavigateNotifier`) |
| Microphone / speech | Voice capture start |
| Photos | Photo picker path |
| Location When In Use | Place resolution / travel origin (`LocationProvider.ensureAuthorized`) — not at launch for search-only last-known |

### Privacy manifest

`Scedra/PrivacyInfo.xcprivacy`: `NSPrivacyTracking` false; empty tracking domains and collected data types; Accessed API reasons for UserDefaults (`CA92.1`) and file timestamp (`C617.1`).

### Analytics consent

See [analytics-posthog.md](analytics-posthog.md). Opt-in only; no session replay; no appointment payloads.

## Intended behavior

The app asks when a feature needs permission. Declining analytics or notifications must not block core Capture → Confirm. Write-only calendar still allows Confirm saves with reduced read/conflict capability.

## Architecture

Permissions are feature-scoped; there is no central permission manager type. Analytics records `calendar_permission_result` from calendar access and `permission_result` for notifications (`HomeGapNotifier` / `LeaveToNavigateNotifier`). Other `permission_result` / `feature_used` tokens remain proposed in [../future/richer-permissions-analytics.md](../future/richer-permissions-analytics.md).

## Key files / types

| Symbol | File |
|---|---|
| Info plist keys | `Scedra.xcodeproj/project.pbxproj`, `Scedra-Info.plist` |
| `PrivacyInfo.xcprivacy` | `Scedra/PrivacyInfo.xcprivacy` |
| `LocationProvider` | `Scedra/LocationProvider.swift` |
| Speech / photo errors | `SpeechCapture.swift`, `PhotoTextRecognizer.swift` |
| Policy copy | `privacy.html`, `AnalyticsConsentView.swift`, Settings privacy card |

## Inputs / outputs

System auth status → feature enabled or user-visible error strings pointing at Settings → Scedra.

## Dependencies

EventKit, CoreLocation, AVFoundation, Speech, Photos, UserNotifications, PostHog (optional).

## State

OS-level authorization; Scedra only stores analytics choice and last-known location for search.

## Errors / edge cases

- Calendar denied → save errors `noAccess`.
- Simulator: no mic; location via Features → Location.
- Photo path uses library picker; dedicated camera usage string is not present in INFOPLIST keys today.

## Privacy (product rules)

From code + `privacy.html`:

- No Scedra accounts/servers for scheduling.
- On-device OCR; Apple may process speech.
- Maps receives what is needed for search/ETA; handoff passes coordinates to Maps apps.
- PostHog: usage events + basic device fields + installation id; deletion via emailed analytics ID.
- Local retention: tasks, originals, last-known location ≤ 7 days for search.

## Limitations

**Release checklist — App Store privacy disclosures vs code:**

| Area | Current | Needed before App Store release with PostHog |
|---|---|---|
| `privacy.html` | Describes opt-in PostHog, no titles/places/transcripts, US host, deletion via analytics ID | Keep in sync; **no change required** for session-id preservation or onboarding/launch events added in this PR |
| `PrivacyInfo.xcprivacy` | `NSPrivacyTracking` false; **empty** `NSPrivacyCollectedDataTypes` | Declare optional analytics-related collected data types that match Connect (e.g. Product Interaction, Device ID / installation id) with **linked to user** + **used for analytics** + **not used for tracking**, collected only after consent — or document why Connect answers differ from an empty manifest |
| App Store Connect privacy answers | Must match shipping behavior | Yes to Product Interaction (usage events); Yes to Device ID (PostHog installation identifier); No to tracking; explain data not used for ads; note third party PostHog (US) |

Do not set `NSPrivacyTracking` true unless advertising/tracking APIs are added.

## Testing

Capture tests assert required usage description keys exist in the built bundle. Analytics tests assert sanitizer privacy invariants.

## Future

Richer permission analytics; keep policy HTML and in-app sheets in sync when behavior changes.
