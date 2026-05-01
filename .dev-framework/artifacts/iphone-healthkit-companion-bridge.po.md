# PO Artifact — iPhone HealthKit Companion App as Watch Bridge

## Problem Statement
The FormCheck Mac app cannot access HealthKit or start/stop Apple Watch workouts. The
existing pyobjc HealthKit path silently fails — an Electron dev-mode app has no
`com.apple.developer.healthkit` entitlement, so the authorization dialog never appears,
heart rate always returns None, and no workout is ever recorded in the Fitness app.
macOS Shortcuts has no "Start Workout" / "End Workout" actions.

A small native Swift app on iPhone, with a paid Apple Developer account ($99/year),
gets full HealthKit access and can start/stop HKWorkoutSessions on the paired Apple
Watch. It exposes a local HTTP server on the home WiFi network. The Mac FormCheck
backend calls its endpoints instead of the broken Shortcuts/pyobjc paths.

---

## User Stories

1. As a user, I tap the companion app on my iPhone before a workout, then start a
   FormCheck session on my Mac — a workout (type: Other) starts on my Apple Watch
   automatically, recording calories, active minutes, and heart rate in the Fitness app.

2. As a user, I see a live heart rate reading in the FormCheck sidebar, updating every
   30 s during my session.

3. As a user, when I click Stop Session, the Watch workout ends and the session summary
   shows calories burned plus avg/max heart rate from the completed workout.

4. As a user, when I generate the Weekly Report, the Ollama training plan has context
   about my calorie burn per session, average sleep, resting heart rate, and VO2 max
   (if available) — enabling meaningful, personalised recommendations.

5. As a user, if I forget to open the companion app before a session, FormCheck starts
   normally with a warning in the log — nothing crashes, heart rate just shows blank.

---

## Functional Requirements

### FR-1: iPhone Companion App — Local HTTP Server
- Swift app using `NWListener` to host an HTTP server on a fixed port (e.g. 8766)
- Advertises itself via Bonjour (`_formcheck._tcp`) for automatic discovery by Python
- Starts the HTTP server on app launch; keeps it alive via silent `AVAudioSession`
  (category `.playback`, option `.mixWithOthers`) — does not interrupt Spotify or
  any other audio app
- No UI required beyond a minimal status screen (server address + last event)

### FR-2: Companion App — Endpoints
| Method | Path | Action |
|--------|------|--------|
| POST | `/start_session` | Start `HKWorkoutSession` type Other on Watch |
| POST | `/stop_session` | End active `HKWorkoutSession`; save workout to HealthKit |
| GET | `/heart_rate` | Return latest HR sample as `{"bpm": 134}` |
| GET | `/session_data` | Return completed workout metrics as JSON (see FR-4) |
| GET | `/weekly_health` | Return rolling 7-day health context as JSON (see FR-5) |
| GET | `/status` | Return `{"status": "ok"}` for Mac-side health check |

### FR-3: Heart Rate
- During an active session, iPhone polls `HKAnchoredObjectQuery` for heart rate
- Returns most recent BPM on GET `/heart_rate`
- If no sample available (Watch not worn), returns `{"bpm": null}`

### FR-4: Post-Session Workout Data (`/session_data`)
- Called by Mac ~4 s after `/stop_session` to allow HealthKit write to complete
- Reads most recently saved HKWorkout and returns:
  ```json
  {
    "calories": 312,
    "avg_hr": 134,
    "max_hr": 158,
    "duration_s": 2700
  }
  ```
- If workout data not yet available: returns `{"error": "not_ready"}` — Mac retries once after 3 s

### FR-5: Weekly Health Context (`/weekly_health`)
- Called by Mac when generating the weekly report
- Reads and returns:
  ```json
  {
    "sleep_avg_hours": 7.2,
    "sleep_last_night_hours": 6.5,
    "resting_hr_avg": 58,
    "vo2max": 42.1
  }
  ```
- `vo2max` key omitted if not recorded on Watch — Python handles missing key gracefully

### FR-6: Mac-side — watchbridge.py Rewrite
- Remove all pyobjc/HealthKit imports entirely
- Remove `pyobjc-framework-HealthKit` from `pyproject.toml`
- New implementation: HTTP calls to companion app via `requests` library
- Discovery: `zeroconf` library for mDNS — finds `_formcheck._tcp` on local network
  automatically; falls back to `iphone.local:8766` if discovery times out (5 s)
- Public interface preserved:
  - `notify_session_start()` → POST `/start_session`
  - `notify_session_stop()` → POST `/stop_session`
  - `get_heart_rate() -> int | None` → GET `/heart_rate`
  - `get_session_data() -> dict | None` → GET `/session_data` (with retry)
  - `get_weekly_health() -> dict | None` → GET `/weekly_health`
- All methods: timeout 10 s, catch all exceptions, log WARNING, return None — never raise

### FR-7: Mac-side — SQLite Schema Migration
- Add nullable columns to `sessions` table:
  `calories REAL`, `avg_hr INTEGER`, `max_hr INTEGER`, `duration_s INTEGER`
- Migration via `ALTER TABLE sessions ADD COLUMN IF NOT EXISTS` at startup
- Existing sessions unaffected (columns NULL)

### FR-8: Mac-side — reporter.py
- Read per-session biometric columns from SQLite when building weekly plan context
- Call `watch.get_weekly_health()` at report generation time for rolling health data
- If columns NULL or health call returns None: omit those fields from Ollama prompt
  gracefully — do not error, do not fabricate values

---

## Non-Functional Requirements
- **No UI required** on companion app beyond a minimal status screen
- **No internet dependency** — all communication is local WiFi only
- **Battery impact** — silent audio with `.mixWithOthers` adds ~1-2% per hour; acceptable
- **No new Mac Python dependencies** beyond `requests` (likely already present) and `zeroconf`
- **Apple Developer account** ($99/year, paid) required for HealthKit entitlement + permanent install
- **All companion HTTP calls are local-network only** — no data leaves the home network

---

## Acceptance Criteria
- [ ] Opening companion app on iPhone starts the HTTP server and shows "Connected" status
- [ ] Spotify (or any other audio) continues playing uninterrupted while companion app is backgrounded
- [ ] Clicking Start Session in FormCheck starts a workout on Apple Watch within 5 s
- [ ] Heart rate value appears and updates in FormCheck sidebar during an active session
- [ ] Clicking Stop Session ends the Watch workout; it appears in the Fitness app with duration + calories
- [ ] Session summary in FormCheck shows calories burned and avg/max HR
- [ ] Weekly Report Ollama prompt includes sleep avg, resting HR, and VO2 max (if present)
- [ ] If companion app is not running, FormCheck session starts normally with a WARNING log — no crash
- [ ] Existing sessions in SQLite display correctly after schema migration (new columns NULL)
- [ ] `pyobjc-framework-HealthKit` removed from `pyproject.toml`

---

## Edge Cases
- Companion app not running when Mac calls an endpoint → 10 s timeout → WARNING log → session continues
- `/session_data` called before HealthKit has written the workout → `not_ready` response → one retry after 3 s → if still missing, store NULL
- Watch not worn during session → HR returns null → sidebar stays blank → no crash
- Two FormCheck sessions in the same day → `/session_data` reads most recent workout by start date
- iPhone switches WiFi networks mid-session → Bonjour re-discovery on next call
- VO2 max never recorded on Watch → key omitted from `/weekly_health` → report generated without it

---

## Dependencies
- **Apple Developer Program** ($99/year) — required before any development begins
- **Xcode** — to build and install companion app on iPhone
- **`zeroconf` Python library** — for mDNS service discovery on Mac side
- **`requests` Python library** — for HTTP calls from Mac (likely already present)
- **`NWListener` + `Network.framework`** — Swift, built into iOS, no extra dependencies
- **`HealthKit.framework`** — Swift, built into iOS, requires entitlement
- **`AVFoundation`** — for silent background audio session
