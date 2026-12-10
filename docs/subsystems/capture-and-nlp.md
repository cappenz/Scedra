# Capture and NLP

## Purpose

Turn spoken words, a photo/screenshot, or typed text into one or more `DraftEvent` values for Review. Parsing is on-device (Foundation `NSDataDetector`, custom regex/clock parsers, Vision OCR). There is no separate cloud AI provider for scheduling text.

## Current implementation

### Capture modes (`ContentView`)

- **Voice** — `SpeechCapture` keeps the mic open until Stop; Apple `SFSpeechRecognizer` transcripts feed the composer. Audio stays in memory buffers (not written to disk).
- **Photo** — `PhotosPicker` → `PhotoTextRecognizer.recognizeText(in:)` (Vision, on-device) → `OCRTextNormalizer.readablePhotoTranscript` for the Review transcript; optional `OriginalImageStore.save` for later “View original”.
- **Type** — free-text field; same extractor path.

`EventExtractor.drafts(from:)` is the shared NLP entry. It prefers `CalendarCardParser` for portal/card layouts, otherwise normalizes OCR-ish text and extracts dates, clocks, ranges, titles, and places.

### Analytics hooks

On parse: `scheduling_started` (`input_method` = voice|photo|type), `ai_processing_started/completed/failed` with `kind` `schedule_parse` or `photo_text`.

### Composer policy

`CaptureComposerPolicy.afterSuccessfulSave` empties source/transcript only after Confirm succeeds. Failed save or swipe-back leaves text.

## Intended behavior

Appointment titles stay as spoken / typed / OCR’d. UI chrome follows phone language. Duration defaults to 60 minutes when assumed. Confirm remains the only EventKit write; capture never writes the calendar.

## Architecture

```mermaid
flowchart LR
  Voice[SpeechCapture] --> Text[sourceText / transcript]
  Photo[PhotoTextRecognizer] --> Text
  Type[TextField] --> Text
  Text --> EX[EventExtractor.drafts]
  EX --> Card[CalendarCardParser]
  EX --> Norm[OCRTextNormalizer.normalize]
  EX --> Clock[TimeRangeParser / ClockTimeParser]
  EX --> Drafts[DraftEvent array]
  Drafts --> Review[ReviewView]
```

## Key files / types

| Symbol | File |
|---|---|
| `CaptureMode`, `CaptureComposerPolicy`, `ContentView` | `Scedra/ContentView.swift` |
| `SpeechCapture`, `SpeechCaptureError` | `Scedra/SpeechCapture.swift` |
| `SpeechCapturePolicy` | `Scedra/SpeechCapturePolicy.swift` |
| `PhotoTextRecognizer`, `PhotoTextError` | `Scedra/PhotoTextRecognizer.swift` |
| `OCRTextNormalizer`, `CalendarCardParser` | `Scedra/CalendarCardParser.swift` |
| `EventExtractor`, `TimeRangeParser`, … | `Scedra/EventExtractor.swift` |
| `DraftEvent` | `Scedra/DraftEvent.swift` |
| `OriginalImageStore` | `Scedra/OriginalImageStore.swift` |

## Inputs / outputs

| Input | Output |
|---|---|
| Live speech | Incremental transcript string |
| `UIImage` | Readable OCR string or `PhotoTextError` |
| Free text | `[DraftEvent]` (possibly empty → capture error) |
| Draft fields | Title, start, duration, location, `hasDate`/`hasTime`, details, `arriveBy`, extras |

## Data flow notes

- Photo OCR runs off the main actor (`Task.detached`) while the UI shows a spinner.
- Weak OCR (few lines, no “location”/digits) triggers a contrast/sharpen retry.
- Extractor `hasDate`/`hasTime` are hints; Review still shows pickers. Confirm uses `CalendarSaveGate` / `hasDisplayedDateAndTime`.

## Dependencies

AVFoundation, Speech, PhotosUI, Vision, Foundation text checking. Permissions: microphone, speech recognition, photo library (see [permissions-privacy.md](permissions-privacy.md)).

## State

Composer: `mode`, `sourceText`, `transcript`, `drafts`, `showReview`, photo read generation/task cancellation, `shouldClearComposerAfterReview`.

## Errors / edge cases

- Speech: denied / undetermined / offline / simulator mic / no speech detected (`SpeechCaptureError`).
- Photo: unreadable image, recognition failure, no text (`PhotoTextError`).
- Hostile OCR (suite/room/age numbers) must not become the clock — covered by photo time tests.
- Portal/chat OCR can still parse while the **readable** transcript stays glued (known issue; see [../future/ocr-readable-transcript.md](../future/ocr-readable-transcript.md)).

## Privacy

Speech audio may go to Apple for recognition. Vision OCR stays on device. Transcripts can be stored in EventKit notes (`Original:`) and locally in `OriginalTextStore` after Confirm — not sent to PostHog.

## Limitations

- No multi-language speech model management beyond the phone language recognizer.
- Readable transcript path intentionally avoids full `normalize` / `repairKnownWords` in places; that gap is tracked as a known failing test.

## Testing

`ScedraCaptureTests`, `ScedraPhotoTimeTests`, `ScedraLogicTests` (type path), coverage capture surfaces. Prefer feeding strings into `EventExtractor` / `PhotoTextRecognizer.readableTranscript` without live mic/camera.

## Future

Readable OCR transcript fixes; optional binding Review’s visible transcript to normalized text while keeping raw OCR separate.
