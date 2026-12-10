# Proposed: place picker hardening

**Status:** proposed — not implemented  
**Tracks:**

- `ScedraPlaceTests.testNamedTownBeatsACloserWrongCity`
- `ScedraPlaceTests.testPickerCasesSeenInLiveAppleMapsResults`

**See also:** [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md), `PlacePicker` in `Scedra/PlaceSearch.swift`, orchestration in `Scedra/PlaceResolver.swift`.

## Problem

1. **Named town vs closer wrong city** — “Coffee in Menlo Park” can fail to prefer the named town when a closer wrong-city branch is ~2 km from the anchor. Distance fallback (~12 km) can admit a wrong city when `hit.city` is non-empty but does not match.
2. **Live Maps shapes** — wrong auto-pin or spurious chooser for common results (stadium vs express, generic `lunch` → food POI, Chick-fil-A vs Delivery, parking lot vs venue).

## Intended outcome

- If the user named a city/area and `hit.city` is present, require city/address/name alignment — do not admit a wrong city solely via distance fallback (`satisfiesArea` / equivalent).
- Tighten one-business auto-pick: require name evidence for one-word queries; prefer non-parking on exact-name ties; prefer shorter exact business name over Delivery/Express variants.

## Proposed approach

1. Adjust `PlacePicker.satisfiesArea` (or current equivalent helper in the place stack): when `hit.city` is non-empty, require match against the stated area; remove/limit the 12 km wrong-city admission path.
2. Harden `isOneBusiness` / auto-select ranking:
   - Require `byName` (or equivalent) for one-word auto-pick.
   - Prefer non-parking / non-transit clones when names tie.
   - Prefer shorter exact business name over Delivery/Express suffixes.
3. Keep `PlaceLookup.options` available so the user can correct ambiguous cases.
4. Re-run place tests including live-shaped fixtures; do not loosen assertions.

## Non-goals

- Replacing MapKit with another provider.
- Sending place queries to PostHog.

## Risks

Over-tightening may increase chooser frequency (acceptable vs wrong silent pin). Watch generic POI + home/GPS origin behavior (`PlaceSearchOriginPolicy`).

## Acceptance

Both high-severity place tests pass on simulator with existing fixtures; no regression in remembered-place / named-area `prefersNamedArea` plans.
