# Exploration Brief — Apple Watch / HealthKit Integration via Shortcuts Bridge
*Explored: 2026-05-01*

## Idea
Replace the broken pyobjc HealthKit path with a macOS Shortcuts bridge that starts/stops real Apple Watch workouts, polls live heart rate, reads back post-session biometrics, and feeds sleep + resting HR into the weekly training plan.

## Problem Being Solved
The existing `watchbridge.py` pyobjc approach silently fails: HealthKit requires a signed app bundle with `com.apple.developer.healthkit` entitlement, which an Electron dev-mode app never has. The authorization dialog never appears. Heart rate always returns None. No workout is ever recorded in the Fitness app. The weekly report generates a training plan with zero biometric context.

## Context
- `watchbridge.py` already has `notify_session_start/stop` via `shortcuts run` — but the Shortcuts don't exist yet
- `server.py` calls `watch.notify_session_start/stop` on session start/stop (correct hooks, wrong implementation)
- `reporter.py` generates a weekly plan from SQLite session history only — no HR, calories, sleep, or recovery data
- User: macOS Tahoe, Apple Watch paired via iCloud, no Apple Developer account, sleep tracking active, VO2 max uncertain
- Four macOS Shortcuts (manually created once by user) replace the entire pyobjc path with zero entitlements needed

## Proposed Approaches

- **Shortcuts bridge (4 shortcuts)**: `FormCheck Session Start` → Start Workout (Strength Training) on Watch; `FormCheck Session Stop` → End Workout; `FormCheck Get Heart Rate` → Find Health Samples (Heart Rate, limit 1, newest first) → stdout BPM; `FormCheck Get Session Data` → read last completed workout (calories, duration, avg/max HR) + last night's sleep + resting HR + VO2 max if present → stdout JSON. Python parses stdout in `watchbridge.py`. Post-session data stored in SQLite new columns; `reporter.py` reads them. — *trade-offs: 2–5 s latency per `shortcuts run` call (fine at 30 s HR interval); Shortcuts must be created manually once; Watch must be worn for workout to record*

- **Paid Apple Developer account + signed Electron app**: Sign and notarize the Electron app with HealthKit entitlement; use pyobjc directly. — *trade-offs: $99/year, significant signing/notarization pipeline work, overkill for a local personal app*

## Constraints & Risks
- Shortcuts must be manually built by the user once — app needs clear setup instructions or an in-app checklist
- `shortcuts run` can hang or return non-zero if Watch is not worn; existing try/except in `WatchBridge` handles this gracefully
- Post-session shortcut timing: workout save to HealthKit may lag a few seconds after stop — may need a short sleep before reading back
- VO2 max: read opportunistically, omit from report if absent — do not error
- Sleep data: read last 24h of sleep samples; use total sleep duration + sleep stages if available (Tahoe Shortcuts expose them)

## Open Questions
- [ ] What workout type to use in "Start Workout" — Strength Training vs Traditional Strength Training vs Other (affects calorie algorithm accuracy)
- [ ] Should `reporter.py` pull rolling 7-day sleep/resting HR on every report generation, or cache it per-session in SQLite?
- [ ] Should the app show an in-app Shortcuts setup guide (checklist with deep-link to Shortcuts app) or just document it in README?
- [ ] How to handle the post-session shortcut output format — plain text per field vs single JSON blob (JSON is cleaner but harder to build in Shortcuts UI)

## Suggested Workflow Type
**upgrade-feature** — reworks an existing broken subsystem (watchbridge) and extends two others (reporter, SQLite schema) with a new data pipeline
