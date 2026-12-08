# Known issues (remaining failing tests)

These six failures are **genuine application, display, or localization problems**. They are left failing on purpose. Do not skip, delete, or weaken them. Full analysis: [`FAILURE-INVESTIGATION.md`](FAILURE-INVESTIGATION.md).

The outdated `connectingDriveWindow` / `hopAfter` test was corrected in tests only; it is not listed here.

| Severity | Test | User impact | Recommended future fix (production / catalog — needs separate approval) |
|---|---|---|---|
| **High** | `ScedraDriveTimeTests.testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling` | On back-to-back appointments, a partial Maps result (home minutes known, A→B still missing) can **delete the last good “Drive to B from A”** and write impossible overlapping Drive-home / Drive-to siblings. | Gate the “large gap” home-leg fallthrough in `DriveChainLogic.plan` so mid-pair home legs are not written when between is still required (`shouldRequestBetween` / tight gap). |
| **High** | `ScedraPlaceTests.testNamedTownBeatsACloserWrongCity` | “Coffee in Menlo Park” can fail to auto-pick (or blend with) the named town when a closer wrong-city branch is ~2 km from the anchor. | In `PlacePicker.satisfiesArea`, if `hit.city` is non-empty, require city/address/name match — do not admit a wrong city via the 12 km distance fallback. |
| **High** | `ScedraPlaceTests.testPickerCasesSeenInLiveAppleMapsResults` | Wrong auto-pin or spurious chooser for common Maps shapes (stadium vs express, `lunch` → food POI, Chick-fil-A vs Delivery, parking lot vs venue). | Tighten `isOneBusiness`, require `byName` for one-word auto-pick, prefer non-parking on exact-name ties, prefer shorter exact business name over Delivery/Express. |
| **Medium** | `ScedraCaptureTests.testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle` | Portal screenshots pasted as one Vision blob show a **glued, hard-to-read** Review transcript (parsing may still recover the exam via `normalize`+`lineated`). | Restore `lineated` (and optional portal camelCase spacing) inside `OCRTextNormalizer.readablePhotoTranscript` without calling `normalize` / `repairKnownWords`. |
| **Medium** | `ScedraCaptureTests.testGluedIMessageRecognizedLinesBecomeReadableTranscript` | Chat OCR can show `Thedailly` instead of readable “Daily” in the Review transcript (extraction via `normalize` still works elsewhere). | Light chat unglue in the readable path, or bind Review’s visible transcript to normalized text while keeping raw OCR separately. |
| **Medium** | `ScedraLogicTests.testStringCatalogCoversPhoneLanguages` | New analytics/privacy/travel/place-picker chrome strings lack `en/fr/es/de` in `Localizable.xcstrings` (28 keys). Phone-language UI falls back poorly. | Catalog-only: fill all four localizations for each incomplete key (same pattern as completed analytics strings). |

## Severity notes

- **High:** Can put wrong or missing travel blocks on the calendar, or pin the wrong place — day-planning trust issues.
- **Medium:** Hurts readability or localization of Review/Settings chrome; core Confirm/parsing may still succeed on another path.

## What not to do

- Do not mark these tests `XCTSkip`, delete them, or loosen assertions to green the suite.
- Do not “fix” them by changing expected outputs to match the buggy behavior.
- Production Swift and `Localizable.xcstrings` changes require explicit user approval beyond the test-only / docs-only workstream.
