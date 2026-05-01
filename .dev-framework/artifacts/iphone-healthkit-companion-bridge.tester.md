# Tester Artifact — iPhone HealthKit Companion App as Watch Bridge

## Test Plan

**Scope**: Python backend changes (watchbridge.py, journal.py, server.py, reporter.py)
and Swift companion app behaviour (BridgeServer endpoints, WorkoutSession, HealthKitManager).

**Approach**: Python tests via direct inspection and logic tracing. Swift app tests via
manual verification against a running iPhone + Watch — marked clearly as such.

**Not in scope**: Renderer/frontend changes (none were made).

---

## Test Cases

### Group 1 — watchbridge.py (Python, traceable without running)

**TC-01: Discovery fallback on zeroconf timeout**
- Setup: zeroconf is not installed or `_formcheck._tcp` service not on network
- Action: instantiate `WatchBridge()`, call `get_heart_rate()`
- Expected: `_discover_bridge_url()` waits ≤5 s, returns `http://iphone.local:8766`;
  `_base_url` set to fallback; WARNING logged; `get_heart_rate()` returns `None`
  (connection error to iphone.local)

**TC-02: Thread-safe discovery — no double scan**
- Setup: two threads call `watch._url("/heart_rate")` simultaneously with `_base_url = None`
- Action: inspect `threading.Lock` guards `_discover_bridge_url()` call
- Expected: only one `Zeroconf()` instance created; second thread waits on lock and
  reads already-discovered `_base_url`

**TC-03: `get_heart_rate()` returns None when bridge returns `{"bpm": null}`**
- Input: mock HTTP response `{"bpm": null}`
- Expected: `get_heart_rate()` returns `None` (not 0, not raises)

**TC-04: `get_heart_rate()` parses integer correctly**
- Input: mock HTTP response `{"bpm": 134}`
- Expected: returns `134` (int)

**TC-05: `get_session_data()` retries on `not_ready`**
- Input: first call returns `{"error": "not_ready"}`; second call returns
  `{"calories": 300, "avg_hr": 130, "max_hr": 155, "duration_s": 2400}`
- Expected: `time.sleep(3)` called once; returns correct dict on second call

**TC-06: `get_session_data()` returns None after two `not_ready` responses**
- Input: both calls return `{"error": "not_ready"}`
- Expected: returns `None`, WARNING logged

**TC-07: `get_weekly_health()` filters None values**
- Input: mock response `{"sleep_avg_hours": 7.2, "vo2max": null, "resting_hr_avg": 58}`
  (Note: JSON null becomes Python None via `requests.json()`)
- Expected: returns `{"sleep_avg_hours": 7.2, "resting_hr_avg": 58}` — `vo2max` omitted

**TC-08: All public methods return None/nothing on ConnectionError — never raise**
- Input: companion app not running; `requests.get` raises `ConnectionError`
- Expected: `get_heart_rate()` → `None`, `notify_session_start()` → no exception,
  WARNING logged for each call

---

### Group 2 — journal.py (Python, traceable)

**TC-09: Schema migration is idempotent**
- Setup: run `init_db()` twice on the same database
- Expected: no exception on second run; `OperationalError` ("duplicate column") caught
  silently; all 5 new columns present after first run

**TC-10: `update_session_biometrics()` stores correct values**
- Setup: create a session via `start_session()`
- Action: `update_session_biometrics(sid, calories=312.5, avg_hr=134, max_hr=158, duration_s=2700)`
- Expected: `SELECT calories, avg_hr, max_hr, duration_s FROM sessions WHERE id=sid`
  returns `(312.5, 134, 158, 2700)`

**TC-11: `update_session_biometrics()` accepts all-None values**
- Action: `update_session_biometrics(sid, None, None, None, None)`
- Expected: no exception; all 4 columns remain NULL for that row

**TC-12: Existing sessions unaffected by migration**
- Setup: database with pre-existing session rows (no biometric columns)
- Action: run `init_db()` (applies migration)
- Expected: old session rows still readable; new columns are NULL for old rows

---

### Group 3 — server.py (Python, logic tracing)

**TC-13: `session_summary` sent before biometrics background task**
- Action: trace execution flow of `stop_session` handler
- Expected: `await websocket.send(json.dumps(summary_msg))` appears before
  `asyncio.create_task(_store_biometrics(...))` in code order; summary contains
  `type`, `exercises`, `total_reps` but NOT `calories`/`avg_hr`/`max_hr`

**TC-14: Background biometrics task captures correct `sid`**
- Setup: session with `sid = 42`; state reset sets `state["session_id"] = None`
- Expected: `_bio_sid = sid` captured value `42` before state reset;
  `_store_biometrics(42)` called with correct session ID

**TC-15: Background biometrics task is fire-and-forget**
- Expected: `asyncio.create_task(...)` called (not `await`); stop_session handler
  completes and sends summary without waiting for biometrics

**TC-16: `generate_report` receives health context from `watch.get_weekly_health()`**
- Setup: mock `watch.get_weekly_health()` returning `{"sleep_avg_hours": 7.0}`
- Action: trace `generate_report` call in `handle_client` at `generate_report` message
- Expected: `health_ctx` passed as second arg to `generate_report(days, health_ctx)`

---

### Group 4 — reporter.py (Python, logic tracing)

**TC-17: `_health_context_lines()` returns empty string for None input**
- Input: `health_context=None`
- Expected: returns `""`; Ollama prompt unchanged

**TC-18: `_health_context_lines()` formats all known fields correctly**
- Input: `{"sleep_avg_hours": 7.2, "sleep_last_night_hours": 6.5,
          "resting_hr_avg": 58, "vo2max": 42.1}`
- Expected: output contains all 4 lines with correct `.1f` formatting

**TC-19: `_health_context_lines()` omits missing keys gracefully**
- Input: `{"resting_hr_avg": 58}` (sleep and VO2 absent)
- Expected: only resting HR line present; no KeyError; returns non-empty string

**TC-20: `generate_report(days=30, health_context=None)` unchanged behaviour**
- Action: call with only `days` arg (no health_context)
- Expected: works as before (backward compatible); `_health_context_lines(None)` returns `""`

---

### Group 5 — Swift companion app (manual, requires iPhone + Watch)

**TC-21: App launches and HTTP server starts** *(manual)*
- Action: build and run FormCheckBridge on iPhone in Xcode
- Expected: ContentView shows server address (e.g. `http://192.168.x.x:8766`);
  `GET http://<ip>:8766/status` from Mac returns `{"status":"ok","workout_active":false,"last_hr":null}`

**TC-22: Bonjour service discoverable from Mac** *(manual)*
- Action: run `dns-sd -B _formcheck._tcp` on Mac while app is running on iPhone
- Expected: `FormCheckBridge` service appears within 5 s

**TC-23: `POST /start_session` starts workout on Watch** *(manual)*
- Prerequisite: Apple Watch worn and paired
- Action: `curl -X POST http://<ip>:8766/start_session`
- Expected: workout begins on Apple Watch within 5 s; Workout app opens or ring starts
- Expected: ContentView shows "Workout started"; `GET /status` returns `"workout_active":true`

**TC-24: Heart rate updates during active workout** *(manual)*
- Prerequisite: TC-23 passed; Watch worn
- Action: wait ~15 s; `GET http://<ip>:8766/heart_rate`
- Expected: `{"bpm": <non-null integer>}` returned

**TC-25: `POST /stop_session` ends workout and saves to Health** *(manual)*
- Action: `curl -X POST http://<ip>:8766/stop_session`
- Expected: workout ends on Watch; ContentView shows "Workout ended"
- Expected: workout appears in Health app and Fitness app activity rings

**TC-26: `GET /session_data` returns workout metrics** *(manual)*
- Prerequisite: TC-25 passed; wait 5 s after stop
- Action: `GET http://<ip>:8766/session_data`
- Expected: JSON with `calories`, `avg_hr`, `max_hr`, `duration_s` — all non-null

**TC-27: `GET /weekly_health` returns sleep and HR data** *(manual)*
- Prerequisite: Apple Watch has sleep tracking data (≥1 night)
- Action: `GET http://<ip>:8766/weekly_health`
- Expected: JSON with at least `sleep_avg_hours` and `resting_hr_avg`; no error

**TC-28: App stays alive in background while Spotify plays** *(manual)*
- Action: start Spotify; open FormCheckBridge; press Home; wait 10 min
- Expected: Spotify continues uninterrupted; `GET /status` still responds after 10 min

**TC-29: Session continues if companion app not running** *(manual)*
- Setup: force-quit FormCheckBridge on iPhone
- Action: click Start Session in FormCheck on Mac
- Expected: FormCheck session starts normally; WARNING log entry for bridge;
  no crash; heart rate shows blank in sidebar
