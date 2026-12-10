# Failure investigation (remaining known failures)

Baseline historical run: [`SUMMARY.md`](SUMMARY.md). The outdated `connectingDriveWindow` / `hopAfter` expectation (**#1 below**) was **fixed in tests only** on `main` / PR #3 and is no longer a known failure. The other six remain **genuine** product/catalog bugs — see [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md). Do not skip or weaken them.

Also resolved on the onboarding/docs branch (not listed as known issues):

- `ScedraAnalyticsReleaseBehaviorTests` flake — wait was succeeding on the probe `/batch` before `task_created` flushed; fixed by clearing probe attempts and waiting for `task_created` specifically.
- `testStackKeepsBothAppointmentsWhenOneUsesATimeRange` — “tomorrow” + “friday” collapsed when tomorrow was Friday; fixed to use `monday` + `wednesday`.

---

## Summary table

| # | Test | Classification | Production intentional? | Recommended fix (needs approval for production) |
|---|---|---|---|---|
| 1 | `testConnectingDriveWindowEqualCutMath` | **Outdated test — fixed** | Yes — straddle vs hop split | Done (test-only): `connectingDriveWindow` nil when drive fits; assert `hopAfter` |
| 2 | `testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling` | **Genuine app bug** | Keep policy yes; zero-gap home fallthrough no | **Production**: do not write mid-pair home legs when between is still required |
| 3 | `testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle` | **Genuine display bug** (parsing OK) | Partially — light display cleanup was intentional; glued blob unreadability is collateral | **Production**: restore lineation (not word-repair) in `readablePhotoTranscript` |
| 4 | `testGluedIMessageRecognizedLinesBecomeReadableTranscript` | **Genuine display bug** (parsing OK) | Same as #3 | **Production**: light chat/portal unglue for display, or show normalized text in Review |
| 5 | `testStringCatalogCoversPhoneLanguages` | **Genuine incompleteness** | No — sibling strings in the same diff are fully localized | **Catalog-only**: fill `en/fr/es/de` for incomplete keys in `Localizable.xcstrings` |
| 6 | `testNamedTownBeatsACloserWrongCity` | **Genuine app bug** | No — contradicts “honor named city” comments | **Production**: fix `satisfiesArea` (no 12 km override when city is known and wrong) |
| 7 | `testPickerCasesSeenInLiveAppleMapsResults` | **Genuine app bugs** (WIP PlacePicker) | Tests encode intended picker behavior; scoring does not meet them | **Production**: fix `isOneBusiness`, one-word `byName` gate, parking preference |

**Not environmental.** The six remaining failures fail deterministically. Network and calendar permissions were available when investigated (`ScedraPlaceNetworkTests` and `ScedraDriveChainStoreTests` passed).

---

## 1. `ScedraDriveTimeTests.testConnectingDriveWindowEqualCutMath`

**File:** [`ScedraTests/ScedraDriveTimeTests.swift`](../../ScedraTests/ScedraDriveTimeTests.swift) (~L1095)

### Intended purpose
Unit/white-box check of the equal-cut math for a connecting drive sibling: invalid minutes → nil; drive shorter than the gap; zero/small/odd gaps that must straddle the A.end–B.start seam.

### Expected vs actual (failing case)
| Input | Expected | Actual |
|---|---|---|
| `firstEnd=14:00`, `secondStart=14:20`, `minutes=12` (gap 20 ≥ drive 12) | non-nil window `start=14:00`, `end=14:12` | **`nil`** |

Other cases in the same test (zero gap straddle, small gap, odd minutes) still match current production.

### Exact cause
Working-tree `DriveChainLogic.connectingDriveWindow` is now **straddle-only**:

```277:302:Scedra/DriveChainLogic.swift
    /// Back-to-back straddle only: Maps minutes do not fit in the gap...
    static func connectingDriveWindow(...) -> (start: Date, end: Date)? {
        ...
        guard gap < duration else { return nil }
        ...
    }

    /// Stay-out hop: Maps minutes after A, never the free gap.
    static func hopAfter(_ firstEnd: Date, minutes: Int) -> (start: Date, end: Date)?
```

`plan` uses `connectingDriveWindow` only when `gap < aToB`, and `hopAfter` when the drive fits (`shouldWriteStayOutHop`). Committed `41ec3f4` still used one function that returned `(firstEnd, firstEnd+duration)` when `gap >= duration`. The split is **uncommitted**.

### Classification
**Outdated test** — expectations predate the intentional API split.

### Intentional production behavior?
**Yes.** Comments on `connectingDriveWindow` / `hopAfter`, and passing `testTightGapWritesOneDriveToBFromA` (20 min gap / 12 min drive still produces a between leg starting at A’s end via the hop path).

### Proposed fix
**Test-only** (no app behavior change):

- For the “fits” inputs, assert `connectingDriveWindow(...) == nil`.
- Assert `hopAfter(time(14), minutes: 12) == (14:00, 14:12)`.
- Keep all straddle assertions as-is.

**Impact on app functionality:** none. Calendar writing already goes through `plan` → `hopAfter`.

---

## 2. `ScedraDriveTimeTests.testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling`

**File:** [`ScedraTests/ScedraDriveTimeTests.swift`](../../ScedraTests/ScedraDriveTimeTests.swift) (~L1591)

### Intended purpose
When Maps is throttled or incomplete on a **zero-gap** day (Boba 14–15 → Target 15–16):

1. With a between estimate: remove stale home-scheme siblings; write from-home / between / to-home as appropriate.
2. With **empty** estimates: **keep** the last good A→B sibling (do not delete on GEOError / nil).
3. With **home minutes but no A→B**: still **keep** that between sibling, because going home cannot fit a zero gap.

### Expected vs actual (failing block)
| Fixture | Expected | Actual |
|---|---|---|
| Home 15/15 each way, **no** between estimate, existing/stale `ek-drive-between` | `removeIdentifiers` empty | **Non-empty** — sibling deleted |

Empty-estimate keep and “with between, remove stale home” parts still pass.

### Exact cause
1. `hasReplacementEstimate` correctly does **not** treat home-via minutes as an A→B replacement (comments L566–570). That part matches the test.
2. But `plan`’s fallthrough when `!goHome` and there is no usable `aToB` always runs:

```505:508:Scedra/DriveChainLogic.swift
                // Large gap without a complete go-home picture: write the home
                // legs we do have. Never invent a 10-hour Drive to B from A.
                appendHomeAfterA()
                appendDriveToBFromHome()
```

On a **zero** gap that still “requests between,” those mid-pair home legs are written anyway. Then `pairAlreadyPlanned` sees `from:boba|to:home` / `from:home|to:target` and treats the stale between sibling as replaced → **deletes** it.

### Classification
**Genuine app bug** (incomplete migration of `plan`). Fixture and keep assertion match the documented policy in `hasReplacementEstimate`.

### Intentional production behavior?
**Partially.**

- Keeping a throttled A→B when home cannot fit: **intentional** (code comments + this test’s new asserts).
- Writing mid-pair home legs on a zero/tight gap under a “Large gap…” comment: **not intentional** — contradicts the comment and the keep policy.

### Proposed fix
**Production** (requires explicit approval; do not “fix” the test):

- Gate the L505–508 fallthrough so it only runs when a home detour is still the model (e.g. large gap / `!shouldRequestBetween(...)`).
- When between is still required but missing, write **no** mid-pair home legs so `pairAlreadyPlanned` stays false and the keep filter retains `ek-drive-between`.
- Optionally extend the same test to assert mid-pair home legs are absent — strengthening, not weakening.

**Impact on app functionality:** On tight/zero gaps, a partial Maps result (home legs known, A→B still pending) no longer deletes the last good “Drive to B from A,” and the day no longer gets impossible overlapping Drive-home / Drive-to siblings for that pair.

---

## 3. `ScedraCaptureTests.testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle`

**File:** [`ScedraTests/ScedraCaptureTests.swift`](../../ScedraTests/ScedraCaptureTests.swift) (~L92)

### Intended purpose
Messy portal OCR (doubled letters, label noise) must become a **readable** Review transcript (line breaks, key phrases) and still extract title **Annual Physical Exam** (not Check-in).

### Expected vs actual
| Check | Expected | Actual |
|---|---|---|
| `transcript.contains("\n")` for lined blocks, glued blob, and newline-joined text | true | **false** on the glued-blob path (`messyLines.joined()` with no separator) — single line `Appointoointment DetaililsAnnual Physical Exam…` |

### Exact cause
`OCRTextNormalizer.readablePhotoTranscript` (current) only strips weird spaces/symbols and re-joins existing newlines. It no longer calls `lineated` or camelCase portal splits. Commit `41ec3f4` moved de-glue/repair into `normalize` for **parsing**, with an explicit comment that those steps are not for the readable transcript. `CalendarCardParser.draft` still uses `lineated(OCRTextNormalizer.normalize(...))` for extraction.

The failing transcript in the log is the **single Vision blob** path. Geometry-separated blocks still get `\n` from `assembleLines` before readable cleanup.

### Classification
**Genuine display / Review-transcript bug** relative to what the test protects. Parsing of the same content can still succeed through `normalize`+`lineated`. Not environmental; not a bad fixture (realistic OCR glue).

### Intentional production behavior?
**Partially.** Light display cleanup (no casing rewrite) in `41ec3f4` is intentional. Losing portal lineation for a one-block paste is **collateral** and hurts Review readability (`draft.sourceText` uses `readablePhotoTranscript`).

### Proposed fix
**Production** (approval required):

- Restore **`lineated`** (and optionally portal camelCase spacing) inside `readablePhotoTranscript` **without** calling `normalize` / `repairKnownWords`, so title casing guarantees in photo-time tests stay intact.
- Do **not** drop the `\n` or exam-title assertions.

**Test-only alternative (not preferred):** stop requiring invented newlines on a single glued blob and assert extraction via `EventExtractor.drafts(from: rawJoined)` instead. That abandons a Review-display guarantee; only consider if product explicitly accepts raw glued OCR on screen.

**Impact:** Review “original/transcript” text becomes readable again for portal screenshots; Confirm/parsing behavior unchanged if already going through `normalize`.

---

## 4. `ScedraCaptureTests.testGluedIMessageRecognizedLinesBecomeReadableTranscript`

**File:** [`ScedraTests/ScedraCaptureTests.swift`](../../ScedraTests/ScedraCaptureTests.swift) (~L165)  
**Fixture:** `ScedraChatScreenshotTests.gluedIMessageOCR` (includes `Thedailly Grind!`, status bar `3:27`)

### Intended purpose
Glued iMessage OCR blocks assemble into a readable transcript that still contains “Daily”, the street number, and extracts a Daily Grind / Coffee draft at 11:00.

### Expected vs actual
| Check | Expected | Actual |
|---|---|---|
| `transcript.localizedCaseInsensitiveContains("Daily")` | true | **false** — `Thedailly` does not contain `daily` (double `l`). XCTest message showed `3:27` (first line of transcript; assertion truncates at newline). |

Geometry newlines from `assembleLines` are fine; the failure is **word repair**, not line breaks.

### Exact cause
Same `41ec3f4` split: `repairKnownWords` / `splitGluedChatWords` run in `normalize` (parsing), not in `readablePhotoTranscript` (display). Separate chat fixture tests that call the parsing path still extract Daily Grind.

### Classification
**Genuine display bug** for Review-facing transcript. Fixture is realistic. Not environmental.

### Intentional production behavior?
**Partially** — same as #3. Parsing intentionally owns repair; display no longer does, so Review can show `Thedailly`.

### Proposed fix
**Production** (approval required), pick one:

1. Light chat unglue / known-token spacing in `readablePhotoTranscript` without lowercasing protected title words; or  
2. Bind Review’s visible transcript to normalized text while keeping a raw OCR artifact elsewhere.

Do not weaken `contains("Daily")` without an equal display guarantee.

**Impact:** Chat photo Review text becomes human-readable; extraction paths that already call `normalize` stay as they are.

---

## 5. `ScedraLogicTests.testStringCatalogCoversPhoneLanguages`

**File:** [`ScedraTests/ScedraLogicTests.swift`](../../ScedraTests/ScedraLogicTests.swift) (~L2230)

### Intended purpose
Every key in `Localizable.xcstrings` has non-empty `en`, `fr`, `es`, and `de` (phone languages per [`README.md`](../../README.md)).

### Expected vs actual
| Expected | Actual |
|---|---|
| Missing list `[]` | **28 incomplete keys**, all missing `en,fr,es,de` (empty `localizations`) |

Includes analytics/privacy consent copy, place-picker prompts, travel save/retry strings, `Privacy` / `Privacy Policy`, `%lld/3`, etc. Sibling analytics strings in the same working tree **are** fully localized — this is lag, not a new localization policy.

### Exact cause
New `ScedraString(...)` / consent UI strings were added (uncommitted / untracked views such as `AnalyticsConsentView.swift`) with catalog stubs that have comments but no `localizations` values.

### Classification
**Genuine incompleteness** (catalog lag). The test is correct and should not be weakened.

### Intentional production behavior?
**No.** README and existing catalog entries require the four phone languages.

### Proposed fix
**Catalog-only** in [`Scedra/Localizable.xcstrings`](../../Scedra/Localizable.xcstrings) (not a Swift source file, but still a **production asset** — needs approval before implementation):

- Add `en/fr/es/de` for all 28 keys, matching the style of completed analytics strings.
- Keep the test unchanged.

**Impact:** Localized UI for consent, travel save states, and place-picker prompts; no logic change.

---

## 6. `ScedraPlaceTests.testNamedTownBeatsACloserWrongCity`

**File:** [`ScedraTests/ScedraPlaceTests.swift`](../../ScedraTests/ScedraPlaceTests.swift) (~L697)  
**Production:** untracked [`Scedra/PlaceSearch.swift`](../../Scedra/PlaceSearch.swift)

### Intended purpose
Query `Blue Bottle in Menlo Park` with `requiredArea: "Menlo Park"` must auto-pick the Menlo Park branch, not a closer Palo Alto branch (and not return nil / force a useless chooser).

### Expected vs actual
| Expected | Actual |
|---|---|
| `picked?.city == "Menlo Park"` | **`nil`** |

### Exact cause
`satisfiesArea` allows a **12 km distance fallback** even when `hit.city` is present and wrong:

```299:307:Scedra/PlaceSearch.swift
    static func satisfiesArea(_ hit: PlaceCandidate, area: String, distance: CLLocationDistance?) -> Bool {
        ...
        if let distance { return distance <= 12_000 }
        return false
    }
```

Palo Alto Blue Bottle is ~2 km from a Menlo Park anchor → both hits enter the pool → `isUnambiguousBranch` fails → `best == nil`.

Comments on the picker (“a wrong city must not beat the named restaurant”) and `PlaceCandidate.city` say a named town should be honored.

### Classification
**Genuine app bug** in unfinished PlacePicker area matching. Fixture is correct.

### Intentional production behavior?
**No** for the distance override when city is known. The feature intent is intentional; the fallback implementation is wrong.

### Proposed fix
**Production** (approval required):

- If `hit.city` is non-empty, require city/address/name agreement with the area; **do not** use the 12 km fallback to admit a wrong city.
- Keep the test as-is.

**Impact:** “in Menlo Park” style queries stop auto-picking (or ambiguously blending) the wrong city’s branch.

---

## 7. `ScedraPlaceTests.testPickerCasesSeenInLiveAppleMapsResults`

**File:** [`ScedraTests/ScedraPlaceTests.swift`](../../ScedraTests/ScedraPlaceTests.swift) (~L630)

### Intended purpose
Regression fixtures tuned from live Apple Maps results (`PlaceSearch.swift` comment: “Tuned with the picker tests”). Covers mall vs store address, stadium vs express shuttle, rejecting food for query `lunch`, preferring Chick-fil-A over Delivery, preferring non-parking when both exact-match, and near-spelling.

### Expected vs actual (failing asserts)

| Case | Expected | Actual | Mechanism |
|---|---|---|---|
| Stanford Stadium vs Stadium Express | pick Stadium | **`nil`** | `isOneBusiness` treats names as one (`contains(shortest)`); nearby → ambiguous |
| Sizzling Lunch for query `lunch` | `nil` | **non-nil pick** | substring name score ≥ strong; empty `byName` pool falls back to all `strong` |
| Chick-fil-A vs Delivery | pick Chick-fil-A | **`nil`** | Delivery + restaurant collapsed as one business → ambiguous |
| Parking lot vs 660 Stanford Shopping Center | address `660…` | **`nil`** | exact name lets parking through; both score 1000 → ambiguous |

### Exact cause
WIP scoring / `isOneBusiness` / `byName` fallback / no “prefer non-parking when tied” rule in `PlacePicker.decide` ([`PlaceSearch.swift`](../../Scedra/PlaceSearch.swift)). `pick` is only a thin wrapper over `decide`.

### Classification
**Genuine app bugs** in unfinished PlacePicker. Tests define product intent; implementation does not meet them. Not outdated fixtures.

### Intentional production behavior?
**Tests = intended product behavior.** Current scoring shortcuts are incomplete, not a deliberate acceptance of wrong picks.

### Proposed fix
**Production** (approval required), without softening asserts:

1. Tighten `isOneBusiness` so “Express” / “Delivery” suffixes are not the same place when the query matches the shorter exact name.  
2. For one-word queries, require `byName` before auto-pick (block `lunch` → “Sizzling Lunch”).  
3. When both hits exact-match, prefer non-`isTransitOrParking`.  
4. Prefer the exact shorter business name over Delivery/Express variants.

**Impact:** Fewer wrong auto-pins and fewer spurious “which one?” sheets for common Maps result shapes.

---

## Implementation order (after approval)

1. **Test-only:** #1 (`connectingDriveWindow` / `hopAfter`) — unblocks one failure with zero product risk.  
2. **Catalog:** #5 — fill 28 `Localizable.xcstrings` entries (production asset; no Swift logic).  
3. **Production bugs (explicit approval each or as a batch):** #2 drive-chain fallthrough; #6–#7 PlacePicker; #3–#4 readable transcript.

Do **not** skip, delete, or loosen these tests to force a green run.

### Out of scope without approval
Any change to production Swift under `Scedra/`, UI, settings, entitlements, dependencies, signing, or the shared scheme.
