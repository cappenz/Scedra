# Proposed: readable OCR transcript

**Status:** proposed — not implemented  
**Tracks:**

- `ScedraCaptureTests.testMessyPortalRecognizedLinesBecomeReadableTranscriptAndExamTitle`
- `ScedraCaptureTests.testGluedIMessageRecognizedLinesBecomeReadableTranscript`

**See also:** [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md), `PhotoTextRecognizer`, `OCRTextNormalizer` in `CalendarCardParser.swift`.

## Problem

Portal screenshots and chat OCR often arrive as a Vision blob. **Parsing** via `normalize` + `lineated` may still recover exam titles and times, but the **Review transcript** shown to the user stays glued / hard to read (`readablePhotoTranscript` path). Chat OCR can show artifacts like `Thedailly` instead of readable “Daily”.

## Intended outcome

Review shows a human-readable multi-line transcript for portal and chat captures without breaking extractor success paths or re-introducing aggressive repairs that harm titles.

## Proposed approach

1. Restore `lineated` (and optional portal camelCase spacing) inside `OCRTextNormalizer.readablePhotoTranscript` **without** calling full `normalize` / `repairKnownWords` on that path (those remain for extraction).
2. For chat: light unglue on the readable path, **or** bind Review’s visible transcript to normalized text while keeping raw OCR separately for `Original:` storage.
3. Keep Vision reading-order assembly (`assembleLines` / Y-then-X) as the first stage.
4. Re-run the two capture tests; keep adversarial photo-time tests green.

## Non-goals

- Cloud OCR.
- Changing Confirm save semantics.

## Risks

Over-normalizing readable text might diverge from what Confirm stored as original — decide explicitly whether Original notes store raw vs readable.

## Acceptance

Both medium OCR transcript tests pass; extractor still recovers exam/title cases; no new glued regressions in portal fixtures.
