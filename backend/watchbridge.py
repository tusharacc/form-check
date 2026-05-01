"""watchbridge.py — HTTP client for the FormCheckBridge iPhone companion app.

The companion app (FormCheckBridge) runs on iPhone and exposes a local HTTP server
on port 8766. This module discovers it via Bonjour (_formcheck._tcp) and falls back
to iphone.local:8766 if discovery times out.

All public methods are safe to call unconditionally:
  - If the companion app is not running, they log a WARNING and return None/nothing.
  - They never raise. Sessions always continue regardless of bridge availability.

User setup (one-time):
  1. Sign up for Apple Developer Program ($99/year).
  2. Build and install FormCheckBridge on your iPhone via Xcode.
  3. Open the app on iPhone before starting a FormCheck session.
"""
import threading
import time
from typing import Optional

import requests

from logger import get_logger

log = get_logger(__name__)

_PORT    = 8766
_TIMEOUT_SHORT  = 5    # heart rate poll
_TIMEOUT_MEDIUM = 10   # start/stop session
_TIMEOUT_LONG   = 15   # session data / weekly health


# ── Discovery ─────────────────────────────────────────────────────────────────

def _discover_bridge_url() -> str:
    """Return the companion app base URL via Bonjour, falling back to iphone.local."""
    try:
        from zeroconf import ServiceBrowser, Zeroconf

        found: list[str] = []

        class _Listener:
            def add_service(self, zc, type_, name):
                info = zc.get_service_info(type_, name)
                if info and info.addresses:
                    import socket
                    ip = socket.inet_ntoa(info.addresses[0])
                    port = info.port
                    found.append(f"http://{ip}:{port}")
                    log.info("WatchBridge: discovered bridge at %s", found[-1])

            def remove_service(self, *_): pass
            def update_service(self, *_): pass

        zc = Zeroconf()
        ServiceBrowser(zc, "_formcheck._tcp.local.", _Listener())

        deadline = time.time() + 5.0
        while not found and time.time() < deadline:
            time.sleep(0.1)
        zc.close()

        if found:
            return found[0]
    except Exception as exc:
        log.warning("WatchBridge: Bonjour discovery failed: %s", exc)

    fallback = f"http://iphone.local:{_PORT}"
    log.info("WatchBridge: using fallback URL %s", fallback)
    return fallback


# ── WatchBridge ───────────────────────────────────────────────────────────────

class WatchBridge:
    def __init__(self) -> None:
        self._base_url: Optional[str] = None
        self._lock = threading.Lock()
        log.info("WatchBridge initialised — bridge URL will be discovered on first call")

    def _url(self, path: str) -> str:
        with self._lock:
            if self._base_url is None:
                self._base_url = _discover_bridge_url()
        return f"{self._base_url}{path}"

    def _get(self, path: str, timeout: int) -> Optional[dict]:
        try:
            r = requests.get(self._url(path), timeout=timeout)
            r.raise_for_status()
            return r.json()
        except requests.exceptions.ConnectionError:
            log.warning("WatchBridge: companion app not reachable at %s", self._base_url)
        except requests.exceptions.Timeout:
            log.warning("WatchBridge: GET %s timed out after %ds", path, timeout)
        except Exception as exc:
            log.warning("WatchBridge: GET %s failed: %s", path, exc)
        return None

    def _post(self, path: str, timeout: int) -> bool:
        try:
            r = requests.post(self._url(path), timeout=timeout)
            r.raise_for_status()
            log.info("WatchBridge: POST %s OK", path)
            return True
        except requests.exceptions.ConnectionError:
            log.warning("WatchBridge: companion app not reachable at %s", self._base_url)
        except requests.exceptions.Timeout:
            log.warning("WatchBridge: POST %s timed out after %ds", path, timeout)
        except Exception as exc:
            log.warning("WatchBridge: POST %s failed: %s", path, exc)
        return False

    # ── Session control ───────────────────────────────────────────────────────

    def notify_session_start(self) -> None:
        self._post("/start_session", _TIMEOUT_MEDIUM)

    def notify_session_stop(self) -> None:
        self._post("/stop_session", _TIMEOUT_MEDIUM)

    # ── Heart rate ────────────────────────────────────────────────────────────

    def get_heart_rate(self) -> Optional[int]:
        """Return latest heart rate in bpm, or None."""
        data = self._get("/heart_rate", _TIMEOUT_SHORT)
        if data is None:
            return None
        bpm = data.get("bpm")
        if bpm is None:
            return None
        try:
            return int(bpm)
        except (TypeError, ValueError):
            return None

    # ── Post-session data ─────────────────────────────────────────────────────

    def get_session_data(self) -> Optional[dict]:
        """Return completed workout metrics, retrying once if HealthKit isn't ready yet.

        Returns dict with keys: calories, avg_hr, max_hr, duration_s — or None.
        """
        data = self._get("/session_data", _TIMEOUT_LONG)
        if data is None:
            return None
        if data.get("error") == "not_ready":
            log.info("WatchBridge: session_data not ready — retrying in 3 s")
            time.sleep(3)
            data = self._get("/session_data", _TIMEOUT_LONG)
        if not data or data.get("error"):
            log.warning("WatchBridge: session_data unavailable after retry")
            return None
        return {
            "calories":   data.get("calories"),
            "avg_hr":     data.get("avg_hr"),
            "max_hr":     data.get("max_hr"),
            "duration_s": data.get("duration_s"),
        }

    # ── Weekly health context ─────────────────────────────────────────────────

    def get_weekly_health(self) -> Optional[dict]:
        """Return rolling 7-day health context for the weekly report, or None."""
        data = self._get("/weekly_health", _TIMEOUT_LONG)
        if data is None:
            return None
        return {k: v for k, v in data.items() if v is not None}
