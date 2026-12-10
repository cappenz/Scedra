# Proposed: complete string catalog localizations

**Status:** proposed — not implemented  
**Tracks:** `ScedraLogicTests.testStringCatalogCoversPhoneLanguages`  
**See also:** [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md), [../subsystems/localization.md](../subsystems/localization.md)

## Problem

Newer analytics / privacy / travel / place-picker chrome strings lack full `en` / `fr` / `es` / `de` entries in `Scedra/Localizable.xcstrings` (on the order of ~28 incomplete keys at last known-issues write-up). Phone-language UI falls back poorly (empty or English-only).

## Intended outcome

Every key used via `ScedraString` / catalog lookup has translations for all four supported languages, matching the pattern already used for completed analytics strings.

## Proposed approach

1. Run / inspect the failing catalog coverage test to list incomplete keys.
2. **Catalog-only** edit to `Localizable.xcstrings` — fill `en/fr/es/de` for each key.
3. Prefer professional translation consistency with existing tone (short, direct).
4. Re-run `testStringCatalogCoversPhoneLanguages` — expect green without production Swift changes.
5. Optionally audit hard-coded `Text("…")` in onboarding/Settings and migrate to catalog keys in a follow-up.

## Non-goals

- In-app language picker (explicitly rejected by product).
- Translating user capture content / event titles.

## Risks

Incorrect translations; merge conflicts on the large xcstrings file — keep diffs key-scoped.

## Acceptance

- Catalog test passes.
- Spot-check Settings Privacy + consent sheet in fr/es/de simulator language.
