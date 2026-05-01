# Reviewer Artifact — iPhone HealthKit Companion App as Watch Bridge

## Review Summary
All Python backend changes (watchbridge.py, journal.py, server.py, reporter.py, pyproject.toml)
are structurally sound and well-integrated. Two high-severity issues require fixes before
advancing: a wrong HealthKit Swift API that will not compile, and a stop_session UX regression
that delays the session summary by up to 20 seconds. Three medium issues need attention.

---

## Issues by Severity

### High

**H1 — WorkoutSession.swift: `store.startWatchApp(toHandle:)` is the wrong API**
File: `FormCheckBridge/FormCheckBridge/WorkoutSession.swift` line 21

```swift
let (sess, bldr) = try await store.startWatchApp(toHandle: config)  // ❌ won't compile
```

`HKHealthStore.startWatchApp(toHandle:)` launches a paired Watch app extension — it requires
a watchOS companion target in the Xcode project and does not return a tuple. The code will
fail to compile.

The correct iOS 17+ API for a phone-initiated workout that mirrors to Watch:
```swift
let session = try HKWorkoutSession(healthStore: store, configuration: config)
let builder = session.associatedWorkoutBuilder()
builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
session.startActivity(with: .now)
try await builder.beginCollection(at: .now)
```
`HKWorkoutSession` created on iPhone (iOS 17+) automatically mirrors to the paired Watch
without a WatchKit extension. Fix: replace `startWatchApp` with this pattern.

---

**H2 — server.py: `await asyncio.sleep(4)` blocks session_summary for up to ~20 seconds**
File: `backend/server.py` lines 473–480

The biometrics fetch sits between `end_session()` and `session_summary` send:
```python
await asyncio.sleep(4)                              # waits 4 s
session_bio = await loop.run_in_executor(...)       # waits up to 15 s (+ 3 s retry)
...
await websocket.send(json.dumps(summary_msg))       # user waits up to ~22 s total
```

The user clicks Stop Session and waits up to 22 seconds before seeing the summary.
The biometrics are a nice-to-have enrichment — they should not gate the summary.

Fix: fire the biometrics fetch as a background task; send `session_summary` immediately;
store biometrics when the background task completes.
```python
# Send summary immediately
await websocket.send(json.dumps(summary_msg))

# Fetch and store biometrics in background (fire and forget)
async def _fetch_and_store_bio():
    await asyncio.sleep(4)
    bio = await loop.run_in_executor(None, watch.get_session_data)
    if bio and sid is not None:
        await loop.run_in_executor(None, lambda: update_session_biometrics(sid, **bio))

asyncio.create_task(_fetch_and_store_bio())
```

---

### Medium

**M1 — watchbridge.py: `_discover_bridge_url()` is not thread-safe**
File: `backend/watchbridge.py` lines 79–81

`_url()` is called from multiple executor threads (HR poll, session data, etc.). If two
calls arrive simultaneously while `self._base_url is None`, both enter `_discover_bridge_url()`
and run two parallel 5-second Bonjour scans. Harmless but wasteful.

Fix: add a `threading.Lock` around the discovery check:
```python
self._lock = threading.Lock()

def _url(self, path):
    with self._lock:
        if self._base_url is None:
            self._base_url = _discover_bridge_url()
    return f"{self._base_url}{path}"
```

---

**M2 — BridgeServer.swift: `stateUpdateHandler` strongly captures `self`, creating a retain cycle**
File: `FormCheckBridge/FormCheckBridge/BridgeServer.swift` lines 30–34

```swift
listener.stateUpdateHandler = { state in
    if case .ready = state {
        let addr = self.localIPAddress() ?? "iphone.local"  // strong capture
```

`self.listener` holds `listener`, `listener` holds the closure, closure holds `self` → cycle.
Fix: `{ [weak self] state in guard let self else { return }; ... }`

---

**M3 — HealthKitManager.swift: sleep query has no source deduplication**
File: `FormCheckBridge/FormCheckBridge/HealthKitManager.swift` lines 56–100

Sleep samples are queried with `predicate: nil` (all sources). If iPhone and Apple Watch
both record sleep (common), a single night's sleep is double-counted. The 7-day average
and last-night hours would be inflated. Fix: add a source predicate to prefer Watch data,
or use `HKSource.default()` to filter to Apple Health's own aggregated samples.

```swift
let watchSource = HKSource.default()
let sourcePred = HKQuery.predicateForObjects(from: [watchSource])
let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [timePred, sourcePred])
```

---

### Low

**L1 — WorkoutSession.swift: `NSObject` subclass is unnecessary**
Line 4: `final class WorkoutSession: NSObject`. No Objective-C bridging or delegation
requiring `NSObject` is used. Remove it — pure Swift class is sufficient.

**L2 — AudioKeepAlive.swift: silent CAF file regenerated on every app launch**
The PCM buffer is written to a temp file on each `start()` call. The temp file persists
across calls but the write still runs. Cache the file URL and skip writing if it already
exists and is non-empty.

**L3 — BridgeController.swift: `currentHeartRate()` has a UI side effect**
`currentHeartRate()` fires a `Task { self.lastHR = hr }` as a side effect of reading a
value. This is unexpected for a getter. Move the UI update to the main actor property
observer on `WorkoutSession.latestHeartRate` instead, or rename to `readHeartRate()`.

---

## Approval Status

**NOT APPROVED — 2 High issues must be resolved before advancing.**

- H1 blocks compilation entirely
- H2 is a significant UX regression (22-second delay after stopping a session)
- M1–M3 must also be fixed before proceeding
- L1–L3 can be filed as bugs and fixed post-merge
