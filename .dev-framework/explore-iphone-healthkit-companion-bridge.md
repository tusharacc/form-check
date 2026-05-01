# Exploration Brief — iPhone HealthKit Companion App as Watch Bridge
*Explored: 2026-05-01*

## Idea
Build a small background-only Swift app on iPhone that exposes a local HTTP server,
acting as a HealthKit bridge: starts/stops real Apple Watch workouts, streams live
heart rate, and reads back biometric data — all triggered by the Mac FormCheck backend
over local WiFi.

## Problem Being Solved
macOS Shortcuts has no "Start Workout" / "End Workout" actions. The pyobjc HealthKit
path on Mac requires a paid developer entitlement the Electron app can never have.
Result: no workout is ever recorded in Fitness app, heart rate always returns None,
and the weekly report has zero biometric context. The iPhone, paired to the Watch,
has full HealthKit access and can control workout sessions natively.

## Context
- `watchbridge.py` already calls `shortcuts run` for session start/stop — endpoints exist,
  implementation just needs to swap from Shortcuts to HTTP calls to iPhone
- `server.py` has heart_rate_loop, analysis_loop, session start/stop hooks — all correct
- `reporter.py` generates weekly plan from SQLite only — no biometric context today
- User has prior Swift experience; infrastructure (Xcode, Apple ID) already in place
- $99/year Apple Developer Program chosen — permanent install, no re-signing friction
- Both Mac and iPhone on same WiFi; no cloud dependency needed

## Proposed Approaches

- **iPhone HTTP bridge (chosen)**: Swift app with NWListener local HTTP server broadcasting
  via Bonjour (_formcheck._tcp) for zero-config discovery. Endpoints: POST /start_session
  (starts HKWorkoutSession type Other on Watch), POST /stop_session (ends session),
  GET /heart_rate (latest BPM from HKAnchoredObjectQuery), GET /session_data (calories,
  avg/max HR, duration from completed workout), GET /weekly_health (7-day sleep avg,
  resting HR, VO2 max if present). Python discovers iPhone via zeroconf, calls endpoints.
  — *trade-offs: requires $99/year developer account; iPhone must be on same WiFi as Mac;
  app must be running in background (mitigated by Background App Refresh + always-on
  local network entitlement)*

## Constraints & Risks
- iPhone must be on same WiFi network as Mac — workout at home assumed; no roaming support needed
- Background HTTP server requires `com.apple.developer.networking.networkextension` or
  local-network entitlement; NWListener keeps the app alive while advertising the service
- HKWorkoutSession on iPhone mirrors to Watch automatically when Watch is paired and worn
- Post-session data has a ~3–5 s HealthKit write delay after workout ends — GET /session_data
  should be called with a brief delay
- `zeroconf` Python library needed for mDNS discovery (small new dependency)
- If iPhone app is not running when session starts: Python falls back to WARNING log,
  session continues without Watch tracking (same graceful-fail behaviour as today)

## Open Questions
- [ ] Should the iPhone app have any UI at all, or be purely background (status bar icon only)?
- [ ] Should Python cache the discovered iPhone IP for the session, or re-discover on every call?
- [ ] What workout type to send to HKWorkoutSession — Other covers all days (strength/core/cardio/stretches)
- [ ] Should GET /weekly_health be called at report-generation time only, or also cached per-session?

## Suggested Workflow Type
**new-feature** — brand new Swift iPhone app plus targeted changes to watchbridge.py,
server.py, reporter.py, and SQLite schema; no existing feature is being repaired in-place
