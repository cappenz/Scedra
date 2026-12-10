# Localization

## Purpose

UI chrome follows the **phone language** (English, French, Spanish, German). Captured appointment titles and original wording stay as spoken / typed / OCR’d. There is no in-app language picker.

## Current implementation

### Runtime

- `ScedraLocale.followPhoneLanguage()` removes leftover override keys (`scedra.language`, `scedra.locale`) on launch — does **not** rewrite `AppleLanguages`.
- `ScedraString(_:)` loads from the matching `*.lproj` bundle via `String(localized:bundle:locale:)`, falling back to English if empty.
- `RootView` sets `.environment(\.locale, Locale.autoupdatingCurrent)`.
- Date displays use `.locale(.current)` helpers on `Date` (`scedraDisplay`, `scedraHourLabel`).

### Catalog

- `Scedra/Localizable.xcstrings` is the string catalog.
- `CFBundleLocalizations`: en, es, fr, de.

### What is not localized as “content”

Event titles, OCR/speech transcripts, and user-entered places remain raw. Some EventKit note prefixes are multi-language aware when parsing (`Appointment:` / `Rendez-vous` / `Cita:` / `Termin:`).

## Intended behavior

Changing the phone language (and relaunching as needed) switches chrome. Users should not find a Scedra-only language setting. Analytics/privacy strings should exist in all four languages.

## Architecture

```mermaid
flowchart LR
  Phone[Locale.autoupdatingCurrent] --> Locale[ScedraLocale.supportedLanguage]
  Locale --> Bundle[en/fr/es/de.lproj from catalog]
  CallSite[ScedraString / Text LocalizedStringKey] --> Bundle
```

## Key files / types

| Symbol | File |
|---|---|
| `ScedraLocale`, `ScedraString` | `Scedra/ScedraLocale.swift` |
| Catalog | `Scedra/Localizable.xcstrings` |
| Bundle localizations | `Scedra-Info.plist` |

## Inputs / outputs

Phone preferred languages → supported code in `{en,fr,es,de}` (else `en`) → localized chrome string.

## Dependencies

Xcode string catalog build; Foundation localization APIs.

## State

No durable in-app language override (by design).

## Errors / edge cases

- Stale `Bundle.main` after system language change: `ScedraString` bypasses by opening the language `lproj` explicitly.
- Known failure: `ScedraLogicTests.testStringCatalogCoversPhoneLanguages` — analytics/privacy/travel/place-picker chrome keys missing full en/fr/es/de entries ([../future/string-catalog-localization.md](../future/string-catalog-localization.md), [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md)).
- Some onboarding/Settings titles still use raw `Text("Settings")` / English literals in places — prefer `ScedraString` / LocalizedStringKey consistently when touching UI.

## Privacy

Language itself is not sent as a free-text analytics property; device OS fields may include OS name/version only.

## Limitations

Speech recognizer availability varies by language (`SpeechCaptureError.recognizerUnavailableForLanguage`). OCR uses Vision language detection + preferred list.

## Testing

`testStringCatalogCoversPhoneLanguages` (intentionally failing until catalog filled). Prefer catalog-only fixes with product approval.

## Future

Fill incomplete catalog keys for all four languages; audit hard-coded English chrome.
