# Proposed: zero-gap drive replan gate

**Status:** proposed — not implemented  
**Tracks:** `ScedraDriveTimeTests.testZeroGapReplanRemovesStaleHomeLegsAndKeepsThrottleSibling`  
**See also:** [../testing/KNOWN_ISSUES.md](../testing/KNOWN_ISSUES.md), `DriveChainLogic.plan`, `shouldRequestBetween`.

## Problem

On back-to-back appointments, a **partial** Maps result (home minutes known, A→B still missing) can delete the last good “Drive to B from A” sibling and write impossible overlapping Drive-home / Drive-to siblings. Day-planning trust breaks even though a prior pass had a valid between-leg.

## Intended outcome

When a between-leg is still required (`shouldRequestBetween` / tight gap), mid-pair **home legs must not** be written via the “large gap” home-leg fallthrough. Preserve last-good between siblings across throttled / partial Maps passes (existing `DriveChainExistingSibling` intent).

## Proposed approach

1. In `DriveChainLogic.plan` (and any reconcile writer that consumes the plan), gate the large-gap home-leg fallthrough:
   - If `shouldRequestBetween` is true for the pair (or between is required and still missing), do **not** emit mid-pair home legs that would replace a needed A→B.
2. When live between minutes are missing but a plausible existing between sibling exists, keep it (throttle-sibling preservation already partially modeled).
3. Avoid deleting a between identifier solely because fromHome/toHome maps filled first.
4. Re-run zero-gap replan test and adjacent drive-chain store tests.

## Non-goals

- Changing official appointment times.
- Removing home legs for true large gaps (≥ `largeGapMinutes` / 90) where going home is correct.

## Risks

Leaving a stale between when home actually fits — mitigate by clearing between only when home round-trip is known to fit with plausible minutes.

## Acceptance

High-severity zero-gap test passes; demo back-to-back days keep a single connecting drive without overlapping home/to siblings.
