# PO Artifact — Apple Watch / HealthKit Integration via Shortcuts Bridge

## Upgrade Rationale
The existing `watchbridge.py` uses `pyobjc-framework-HealthKit` to read heart rate and
authorize HealthKit access. This silently fails at runtime because an Electron app running
in dev mode has no `com.apple.developer.healthkit` entitlement and no `NSHealthShareUsageDescription`
in Info.plist. The HealthKit authorization dialog never appears, every `get_heart_rate()` call
returns None, and no workout is ever recorded in the Fitness app. This upgrade replaces the
entire pyobjc path with a macOS Shortcuts bridge requiring no developer account, no code
signing, and no entitlements. It also extends the data pipeline so session biometrics and
rolling health context feed into the weekly training plan.

## Migration Strategy (v1 → v2)
- **watchbridge.py**: Remove all pyobjc/HealthKit imports and the `HKHealthStore` path entirely.
  Replace with four subprocess-based methods that call named macOS Shortcuts and parse their output.
  Public method signatures stay the same where possible; new methods added for data fetch.
- **SQLite schema**: Add nullable columns to the `sessions` table for session biometrics.
  Migration is additive — existing rows get NULLs, no data is lost.
- **reporter.py**: Read new biometric columns from SQLite for per-session data; call a new
  Shortcut at report generation time for rolling 7-day health context. If columns are NULL
  (old sessions) or Shortcut fails, omit those fields from the Ollama prompt gracefully.
- **WebSocket protocol**: No changes to message types. `heart_rate` message already exists;
  it will simply start working. No frontend changes required.
- **Shortcuts setup**: Four Shortcuts must be created manually by the user once. Steps are
  documented in README. No in-app checklist required.

## User Stories
1. As a user, when I click **Start Session**, a workout (type: Other) starts on my Apple Watch
   so calories, active minutes, and heart rate are tracked and appear in the Fitness app.
2. As a user, I see a **live heart rate** reading update in the FormCheck sidebar every 30 s
   during a session (currently always blank because HealthKit returns None).
3. As a user, when I click **Stop Session**, the workout ends on my Watch and I can see it
   in the Fitness app with accurate duration and active calorie count.
4. As a user, post-session the sidebar shows **calories burned and avg/max heart rate** from
   the completed workout.
5. As a user, when I generate the **Weekly Report**, the Ollama plan has context about my
   calorie burn per session, average sleep duration, resting heart rate trend, and VO2 max
   (if recorded on my Watch) so the plan recommendations are meaningful.
6. As a user, if a Shortcut call fails (e.g. Shortcut not yet created), the FormCheck session
   continues normally with a WARNING in the log — nothing crashes.

## Functional Requirements

### FR-1: Session Start — Watch Workout
- On `start_session`: call `shortcuts run "FormCheck Session Start"` in a background thread
- Shortcut starts a workout of type **Other** on Apple Watch
- Timeout: 10 s. On failure (non-zero exit or timeout): log WARNING, continue session

### FR-2: Heart Rate Polling
- Every 30 s during an active session: call `shortcuts run "FormCheck Get Heart Rate"`
- Shortcut writes the most recent BPM as a plain integer to `/tmp/formcheck_hr.txt`
- Python reads and parses the file; sends `{"type": "heart_rate", "bpm": <int>}` to client
- On failure or missing file: log WARNING, skip this poll — do not send stale value

### FR-3: Session Stop — End Workout
- On `stop_session`: call `shortcuts run "FormCheck Session Stop"` in a background thread
- Shortcut ends the active Watch workout
- Timeout: 10 s. On failure: log WARNING, continue with session teardown

### FR-4: Post-Session Data Fetch
- After workout stop, wait 4 s to allow HealthKit to persist the workout record
- Call `shortcuts run "FormCheck Get Session Data"`
- Shortcut writes JSON to `/tmp/formcheck_session_data.json`:
  ```json
  {
    "calories": 312,
    "avg_hr": 134,
    "max_hr": 158,
    "duration_s": 2700
  }
  ```
- Parse and store in new SQLite columns on the session row: `calories`, `avg_hr`, `max_hr`, `duration_s`
- Timeout: 15 s. On failure or missing file: columns remain NULL — no error surfaced to user

### FR-5: Weekly Report Health Context
- At `generate_report` time: call `shortcuts run "FormCheck Get Weekly Health"`
- Shortcut writes JSON to `/tmp/formcheck_weekly_health.json`:
  ```json
  {
    "sleep_avg_hours": 7.2,
    "sleep_last_night_hours": 6.5,
    "resting_hr_avg": 58,
    "vo2max": 42.1
  }
  ```
- `vo2max` key is omitted if not recorded — Python handles missing key gracefully
- Pass all present fields as additional context to the Ollama weekly plan prompt
- Timeout: 15 s. On failure: generate report without health context (current behaviour)

### FR-6: SQLite Schema Migration
- Add to `sessions` table: `calories REAL`, `avg_hr INTEGER`, `max_hr INTEGER`, `duration_s INTEGER`
- Migration runs automatically at server startup via `init_db()` using `ALTER TABLE ... ADD COLUMN IF NOT EXISTS`

### FR-7: watchbridge.py Rewrite
- Remove all pyobjc imports and HealthKit code
- New public interface:
  - `notify_session_start()` — unchanged name, new implementation (Shortcuts)
  - `notify_session_stop()` — unchanged name, new implementation (Shortcuts)
  - `get_heart_rate() -> int | None` — reads `/tmp/formcheck_hr.txt` after calling Shortcut
  - `get_session_data() -> dict | None` — calls Shortcut, parses `/tmp/formcheck_session_data.json`
  - `get_weekly_health() -> dict | None` — calls Shortcut, parses `/tmp/formcheck_weekly_health.json`
- All methods: catch all exceptions, log WARNING, return None — never raise

## Non-Functional Requirements
- **No new Python dependencies** — subprocess and json are stdlib
- **No frontend changes** — all new data flows through existing or new WebSocket messages; renderer only needs to display calories/avg_hr in session summary if present
- **Timeouts on all Shortcut calls** — 5 s for HR poll, 10 s for start/stop, 15 s for data/report fetches
- **Session never blocked** — all Shortcut calls run in executor threads; none block the asyncio loop
- **Idempotent schema migration** — `ADD COLUMN IF NOT EXISTS` safe to run on every startup

## Backwards Compatibility
- Old sessions in SQLite: new columns are NULL — reporter omits those fields from prompt, no error
- pyobjc-framework-HealthKit package: can be removed from pyproject.toml dependencies
- `Foundation` / `HealthKit` imports in watchbridge.py: removed entirely — no more silent import errors on machines without pyobjc
- `_HK_AVAILABLE` flag: removed — no longer needed

## Acceptance Criteria
- [ ] Clicking Start Session causes a workout to appear on Apple Watch within 5 s
- [ ] Heart rate value in FormCheck sidebar updates during a session (non-blank)
- [ ] Clicking Stop Session ends the Watch workout; it appears in Fitness app with duration + calories
- [ ] Session summary after stop shows calories burned and avg/max HR (when Watch was worn)
- [ ] Weekly report Ollama prompt includes sleep, resting HR, and VO2 max (if present)
- [ ] If any Shortcut is missing or returns non-zero, session continues with WARNING log — no crash, no user-visible error
- [ ] Existing sessions in DB load and display correctly after schema migration
- [ ] `pyproject.toml` no longer lists `pyobjc-framework-HealthKit` as a dependency
- [ ] README contains step-by-step Shortcuts setup instructions for all four Shortcuts
