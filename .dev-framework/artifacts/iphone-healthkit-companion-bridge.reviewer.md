# Reviewer Artifact — iPhone HealthKit Companion App as Watch Bridge
*Round 2 — reviewing fixes for H1, H2, M1, M2, M3*

## Review Summary
All five High and Medium issues from round 1 are resolved correctly. One additional Low
issue was found during re-review (dead `session_bio` variable). The two Low issues from
round 1 (L2, L3) remain open and will be filed as bugs. No High or Medium issues remain.

---

## Round 1 Issues — Resolution Status

| ID | Severity | Status | Notes |
|----|----------|--------|-------|
| H1 | High | ✅ Fixed | `WorkoutSession.swift` now uses `HKWorkoutSession(healthStore:configuration:)` + `associatedWorkoutBuilder()` + `HKLiveWorkoutDataSource`. `NSObject` subclass also removed (L1 resolved). |
| H2 | High | ✅ Fixed | `session_summary` sent immediately. Biometrics fetched via `asyncio.create_task(_store_biometrics(_bio_sid))` after the send. `_bio_sid` correctly captures `sid` value before state reset. |
| M1 | Medium | ✅ Fixed | `threading.Lock()` added to `WatchBridge.__init__`; `_url()` uses `with self._lock:` correctly. |
| M2 | Medium | ✅ Fixed | `stateUpdateHandler` uses `[weak self]` + `guard let self else { return }`. Retain cycle broken. |
| M3 | Medium | ✅ Fixed | `appleHealthSourcePredicate` computed property added; both sleep helpers use compound predicate with `HKSource.default()`. |

---

## Issues by Severity

### High
*None.*

### Medium
*None.*

### Low

**L2 — AudioKeepAlive.swift: silent CAF file regenerated on every app launch** *(from round 1, still open)*
`start()` always writes a new temp CAF to disk even if it already exists.
File: `FormCheckBridge/FormCheckBridge/AudioKeepAlive.swift`

**L3 — BridgeController.swift: `currentHeartRate()` has a UI side effect** *(from round 1, still open)*
Getter fires a `Task { self.lastHR = hr }` as a side effect.
File: `FormCheckBridge/FormCheckBridge/BridgeController.swift:51`

**L4 — server.py: `session_bio = None` is dead code** *(new)*
`session_bio` is set to `None` at line 474 and never read again — a leftover from the
previous implementation where it was used in `summary_msg`. Safe to remove.
File: `backend/server.py` line 474

---

## Approval Status

**APPROVED** — No High or Medium issues remain. Low issues L2, L3, L4 to be filed as bugs.
