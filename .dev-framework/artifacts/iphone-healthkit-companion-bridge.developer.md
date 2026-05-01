# Developer Artifact — iPhone HealthKit Companion App as Watch Bridge

## Implementation Plan
1. Replace pyobjc path in watchbridge.py with HTTP client (zeroconf + requests)
2. Additive SQLite schema migration in journal.py + update_session_biometrics()
3. server.py: post-stop biometrics fetch, session_summary enrichment, health context to reporter
4. reporter.py: health_context param + Ollama prompt injection
5. pyproject.toml: swap dependency
6. Swift companion app: 7 files, NWListener HTTP server, HKWorkoutSession, HealthKit reads, AVAudioSession keepalive

## Files Changed

### New — Swift app (FormCheckBridge/)
| File | Purpose |
|------|---------|
| `FormCheckBridgeApp.swift` | App entry point, starts BridgeController on launch |
| `BridgeController.swift` | @MainActor coordinator; owns all subsystems; published state for SwiftUI |
| `ContentView.swift` | Minimal status screen (server URL, workout state, last HR, last event) |
| `BridgeServer.swift` | NWListener on port 8766; Bonjour `_formcheck._tcp`; HTTP routing |
| `WorkoutSession.swift` | HKWorkoutSession + HKLiveWorkoutBuilder; HKAnchoredObjectQuery HR streaming; post-session stats query |
| `HealthKitManager.swift` | Authorization; sleep avg/last-night; resting HR 7-day avg; VO2 max |
| `AudioKeepAlive.swift` | AVAudioSession .playback + .mixWithOthers; silent looped buffer keeps app alive |
| `Info.plist` | NSHealthShareUsageDescription, NSHealthUpdateUsageDescription, NSLocalNetworkUsageDescription, NSBonjourServices, UIBackgroundModes=audio |
| `README-SETUP.md` | Xcode signing steps, per-workout flow, troubleshooting |

### Modified — Python backend
| File | Change |
|------|--------|
| `backend/watchbridge.py` | Full rewrite — zeroconf discovery + iphone.local fallback, HTTP client, 5 public methods |
| `backend/journal.py` | Additive migration loop for 4 new columns; `update_session_biometrics()` |
| `backend/server.py` | Imports `update_session_biometrics`; adds 4s post-stop await + biometrics fetch; enriches session_summary; passes health_ctx to generate_report |
| `backend/reporter.py` | `generate_report(days, health_context=None)`; `_health_context_lines()` appends Apple Watch data to Ollama prompt; `_ollama_plan()` receives health_context |
| `backend/pyproject.toml` | Removed `pyobjc-framework-HealthKit`; added `requests>=2.31.0`, `zeroconf>=0.132.0` |

## Code Summary

### watchbridge.py
- `_discover_bridge_url()`: Uses `zeroconf.ServiceBrowser` on `_formcheck._tcp.local.`; waits up to 5 s; falls back to `http://iphone.local:8766`
- `WatchBridge._get/_post`: Shared HTTP helpers with per-call timeouts; catch `ConnectionError`, `Timeout`, and all other exceptions; always return None/False
- `get_session_data()`: Calls `/session_data`; if response is `{"error":"not_ready"}`, sleeps 3 s and retries once
- Discovery is lazy (first call) and cached for process lifetime

### WorkoutSession.swift
- Uses `store.startWatchApp(toHandle:)` — the iOS API that mirrors an HKWorkoutSession to the paired Apple Watch
- `HKLiveWorkoutBuilder` accumulates real-time calorie data on Watch
- `HKAnchoredObjectQuery` with `updateHandler` receives HR samples as they arrive (~every 5 s during workout)
- Post-session: `HKStatisticsQuery` with `.discreteAverage` + `.discreteMax` over workout time window for HR stats

### HealthKitManager.swift
- Sleep: groups `HKCategorySample` (asleep* values only) by calendar day, averages across N nights
- Resting HR: `HKStatisticsQuery` with `.discreteAverage` over 7 days
- VO2 max: most recent `HKQuantitySample` for `.vo2Max`; unit `ml/kg*min`

### BridgeServer.swift
- Raw `NWListener` on TCP port 8766 with Bonjour service registration
- Minimal HTTP/1.1 parsing (method + path from first request line)
- Routes to `BridgeController` async methods; serialises responses to JSON strings
- `localIPAddress()` reads `en0` interface for display in status screen

### reporter.py
- `_health_context_lines()`: Pure function; maps dict keys to human-readable lines; omits missing keys
- Injected between exercise list and schema instruction in the Ollama prompt

## Decisions Made
- **`store.startWatchApp(toHandle:)`** chosen over `HKWorkoutSession(healthStore:configuration:)` because the former is the iOS API that explicitly mirrors to Watch
- **Silent CAF buffer** (not a bundled silence.mp3) to avoid adding binary assets to the repo; generated at runtime in `tmpdir`
- **Lazy discovery** in WatchBridge: avoids 5 s Bonjour wait at server startup when bridge may not be installed
- **session_bio variable scoped above sleep()** in server.py so `session_summary` message always has a reference to it (None if bridge unavailable)
- **`_health_context_lines()` returns `""` for empty/None context** so string concatenation in prompt builder requires no conditional logic
