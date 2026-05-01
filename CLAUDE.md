# formcheck

## Project Overview
A real-time exercise posture coach that runs entirely on your Mac — no cloud, no subscriptions. Your webcam feed never leaves the machine. Electron manages the window and Python lifecycle; a Python asyncio WebSocket server handles the camera loop, pose detection, Ollama form analysis, HealthKit heart rate, rep counting, and SQLite journaling.

## Tech Stack
- **Language:** Python 3.11+ (backend), JavaScript (frontend)
- **Framework:** Electron 30 (frontend), asyncio + websockets (backend — no web framework)
- **Key Libraries:** opencv-python, mediapipe, ollama, websockets, numpy, pygame, pyobjc-framework-HealthKit

## Directory Structure
- `backend/` — Python asyncio WebSocket server + CV/AI pipeline
- `renderer/` — Electron renderer (index.html, app.js, style.css)
- `node_modules/` — npm/Electron dependencies

## Commands
- **Dev:** `npm start` (runs `start.sh` — starts Python backend then opens Electron)
- **Electron only:** `npm run electron`
- **Build:** not detected
- **Test:** not detected
- **Lint:** not detected

## Coding Conventions
not detected

## Key Files
- `main.js` — Electron main process; spawns Python backend, manages BrowserWindow
- `preload.js` — Electron preload/context bridge
- `start.sh` — Launch script; starts backend on port 8765, then Electron; handles cleanup on exit
- `backend/server.py` — Python WebSocket server; session control, camera/analysis/HR loops
- `backend/analyzer.py` — Ollama form analysis (llama3.2-vision:11b or custom modelfile)
- `backend/camera.py` — OpenCV + MediaPipe camera loop, JPEG stream at 30 fps
- `backend/calibrator.py` — MediaPipe PoseLandmarker calibration, angle tracking, rep counting
- `backend/recorder.py` — Session video recording
- `backend/reanalyzer.py` — Dense post-session video reanalysis
- `backend/reporter.py` — Post-session summary + weekly report via Ollama; SQLite reads
- `backend/journal.py` — SQLite journal (sessions + form events)
- `backend/watchbridge.py` — Apple Watch heart rate via HealthKit (pyobjc)
- `backend/wakelock.py` — caffeinate wake lock
- `backend/voice.py` — macOS TTS voice alerts
- `backend/sound.py` — pygame audio cues
- `backend/formcheck.modelfile` — Custom Ollama modelfile for formcheck-vision
- `backend/pyproject.toml` — Python dependencies
- `package.json` — npm/Electron config
