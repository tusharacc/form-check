# Architect Artifact — iPhone HealthKit Companion App as Watch Bridge

## System Design

Two-part implementation connected over local WiFi only:

```
┌──────────────────────────────────┐         WiFi (port 8766)
│   FormCheck Mac (Python)         │ ─────────────────────────────────────►
│   watchbridge.py (rewritten)     │ POST /start_session
│   journal.py (schema migration)  │ POST /stop_session
│   server.py (integration hooks)  │ GET  /heart_rate   (every 30 s)
│   reporter.py (health context)   │ GET  /session_data (post-session)
└──────────────────────────────────┘ GET  /weekly_health (at report time)
                                              │
                                              ▼
                              ┌──────────────────────────────┐
                              │  FormCheckBridge (iPhone)    │
                              │  NWListener HTTP server      │
                              │  Bonjour _formcheck._tcp     │
                              │  HKWorkoutSession → Watch    │
                              │  HKAnchoredObjectQuery → HR  │
                              │  AVAudioSession (keepalive)  │
                              └──────────────────────────────┘
                                              │
                                              ▼ HKWorkoutSession mirrored
                              ┌──────────────────────────────┐
                              │  Apple Watch                 │
                              │  Records calories, HR zones  │
                              │  Appears in Fitness app      │
                              └──────────────────────────────┘
```

Discovery: Python uses `zeroconf` to resolve `_formcheck._tcp` on the local network.
Fallback: `http://iphone.local:8766` if discovery times out after 5 s.
Discovered URL is cached in-memory for the server process lifetime (re-discovered on restart).

---

## Components

### A. iPhone App — `FormCheckBridge/`

Lives at repo root: `FormCheckBridge/FormCheckBridge.xcodeproj`

| File | Responsibility |
|------|---------------|
| `FormCheckBridgeApp.swift` | App entry; starts server + audio on launch |
| `ContentView.swift` | Minimal SwiftUI status screen (server URL, last HR, workout state) |
| `BridgeServer.swift` | `NWListener` HTTP server on port 8766; routes requests to managers |
| `HealthKitManager.swift` | HealthKit authorization; sleep/restingHR/VO2 queries |
| `WorkoutSession.swift` | `HKWorkoutSession` + `HKLiveWorkoutBuilder`; HR anchor query |
| `AudioKeepAlive.swift` | `AVAudioSession` silent audio (.playback + .mixWithOthers) |
| `BonjourAdvertiser.swift` | Registers `_formcheck._tcp` service via `NWListener` parameters |

**Required Xcode capabilities (Signing & Capabilities tab):**
- HealthKit (reads + writes)
- Background Modes: Audio, AirPlay, and Picture in Picture (for silent audio keepalive)

**Required Info.plist keys:**
- `NSHealthShareUsageDescription`
- `NSHealthUpdateUsageDescription`
- `NSLocalNetworkUsageDescription`
- `NSBonjourServices` → `_formcheck._tcp`

### B. Mac Backend — Modified Files

| File | Change |
|------|--------|
| `backend/watchbridge.py` | Full rewrite — HTTP client replacing pyobjc |
| `backend/journal.py` | Add migration + `update_session_biometrics()` |
| `backend/server.py` | Call `get_session_data()` after stop; pass health to reporter |
| `backend/reporter.py` | Accept `health_context` param; fold into Ollama prompt |
| `backend/pyproject.toml` | Remove pyobjc; add requests + zeroconf |

---

## Data Models

### SQLite — `sessions` table (additive migration)
```sql
ALTER TABLE sessions ADD COLUMN calories   REAL;
ALTER TABLE sessions ADD COLUMN avg_hr     INTEGER;
ALTER TABLE sessions ADD COLUMN max_hr     INTEGER;
ALTER TABLE sessions ADD COLUMN duration_s INTEGER;
```
Migration runs in `init_db()` using `try/except OperationalError` (already the pattern).

### iPhone → Mac JSON payloads

**GET /heart_rate**
```json
{"bpm": 134}          // or {"bpm": null} if no sample
```

**GET /session_data**
```json
{"calories": 312, "avg_hr": 134, "max_hr": 158, "duration_s": 2700}
// or {"error": "not_ready"} — Mac retries once after 3 s
```

**GET /weekly_health**
```json
{
  "sleep_avg_hours": 7.2,
  "sleep_last_night_hours": 6.5,
  "resting_hr_avg": 58,
  "vo2max": 42.1        // omitted if never recorded
}
```

**GET /status**
```json
{"status": "ok", "workout_active": false, "last_hr": 134}
```

---

## API Contracts

### watchbridge.py — Public Interface (unchanged names, new implementation)

```python
class WatchBridge:
    def __init__(self) -> None
        # Discovers bridge URL via zeroconf; falls back to iphone.local:8766

    def notify_session_start(self) -> None
        # POST /start_session — timeout 10 s — logs WARNING on failure

    def notify_session_stop(self) -> None
        # POST /stop_session — timeout 10 s — logs WARNING on failure

    def get_heart_rate(self) -> int | None
        # GET /heart_rate — timeout 5 s — returns bpm or None

    def get_session_data(self) -> dict | None
        # GET /session_data — timeout 15 s — retries once after 3 s if not_ready
        # Returns {"calories", "avg_hr", "max_hr", "duration_s"} or None

    def get_weekly_health(self) -> dict | None
        # GET /weekly_health — timeout 15 s
        # Returns {"sleep_avg_hours", "sleep_last_night_hours",
        #          "resting_hr_avg", "vo2max"(optional)} or None
```

### journal.py — New Function

```python
def update_session_biometrics(
    session_id: int,
    calories: float | None,
    avg_hr: int | None,
    max_hr: int | None,
    duration_s: int | None,
) -> None
```

### reporter.py — Signature Change

```python
def generate_report(days: int = 30, health_context: dict | None = None) -> dict
```
`health_context` is the dict from `watch.get_weekly_health()`. If not None, its fields
are appended to the Ollama prompt as additional context lines. `_query_history()` also
reads biometric columns from sessions for per-session calorie context.

### server.py — stop_session hook additions

```python
# After stop_session, in executor thread:
await asyncio.sleep(4)
session_data = await loop.run_in_executor(None, watch.get_session_data)
if session_data and sid:
    update_session_biometrics(sid, **session_data)

# session_summary message gains optional fields:
{"type": "session_summary", "exercises": [...], "total_reps": N,
 "calories": 312, "avg_hr": 134, "max_hr": 158}   # only if session_data present

# generate_report call:
health_ctx = await loop.run_in_executor(None, watch.get_weekly_health)
report = await loop.run_in_executor(None, generate_report, days, health_ctx)
```

---

## Tech Decisions

| Decision | Choice | Reason |
|---|---|---|
| iPhone HTTP framework | `NWListener` (raw) | No dependencies; purpose-built for local network servers |
| HTTP vs WebSocket for bridge | HTTP polling | Simpler both sides; 30 s HR interval needs no push |
| Workout type | `.other` | Covers all exercise types (strength/core/cardio/stretches) |
| Workout recorder | `HKLiveWorkoutBuilder` | Gives real-time calorie accumulation mirrored to Watch |
| HR query method | `HKAnchoredObjectQuery` with update handler | Efficient incremental; avoids re-querying full history |
| Service discovery | zeroconf (`_formcheck._tcp`) + fallback `iphone.local` | Robust to DHCP IP changes; fallback covers zeroconf failures |
| Companion app port | 8766 | One above FormCheck's existing WS server (8765); no conflict |
| Background keepalive | Silent AVAudioSession `.playback` + `.mixWithOthers` | Established pattern; doesn't interrupt Spotify or any other audio |
| reporter health context | Pass as param to `generate_report()` | Server.py owns the WatchBridge instance; keeps reporter.py testable |

---

## Open Questions

- [ ] Should `session_summary` WebSocket message include calories/HR for frontend display, or is that a frontend change outside this feature's scope?
- [ ] Should `_query_history()` in reporter.py include per-session calories/HR in the Ollama prompt for richer context, or just pass the rolling weekly health dict?
- [ ] Zeroconf cache: re-discover on every server startup only, or also re-discover if 3 consecutive HTTP calls fail (bridge IP may have changed)?
