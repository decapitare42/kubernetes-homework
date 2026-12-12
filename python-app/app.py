"""
Kubernetes homework - Python backend + load generator.

One image, two operating modes, selected by the APP_MODE environment variable:
  APP_MODE=server          -> Flask HTTP API (served by gunicorn) on port 5000
  APP_MODE=load-generator  -> sends batches of requests to BACKEND_URL/api/compute
"""
import logging
import os
import socket
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

from flask import Flask, jsonify, request

# Change these two lines for the "update the Python application" experiment (8.2)
APP_VERSION = os.getenv("APP_VERSION", "1.0")
MESSAGE = "Hello from Python v2!"

MAX_COMPUTE_SECONDS = 15.0
DEFAULT_COMPUTE_SECONDS = 5.0

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    stream=sys.stdout,
)
log = logging.getLogger("homework")

app = Flask(__name__)


def hostname() -> str:
    # Inside a Pod the hostname is the Pod name (e.g. python-backend-7d8f9c-abcde)
    return os.getenv("HOSTNAME") or socket.gethostname()


# --------------------------------------------------------------------------- #
# HTTP API (server mode)
# --------------------------------------------------------------------------- #
@app.get("/api/message")
def message():
    return jsonify(message=MESSAGE, application="Kubernetes homework")


@app.get("/api/info")
def info():
    return jsonify(hostname=hostname(), version=APP_VERSION)


def _is_prime(n: int) -> bool:
    if n < 2:
        return False
    if n % 2 == 0:
        return n == 2
    i = 3
    while i * i <= n:
        if n % i == 0:
            return False
        i += 2
    return True


@app.get("/api/compute")
def compute():
    raw = request.args.get("seconds", DEFAULT_COMPUTE_SECONDS)
    try:
        seconds = float(raw)
    except (TypeError, ValueError):
        return jsonify(error=f"invalid 'seconds' value: {raw!r}"), 400
    seconds = max(0.0, min(seconds, MAX_COMPUTE_SECONDS))  # hard cap: 15 s

    start = time.perf_counter()
    deadline = start + seconds
    candidate, primes_found = 2, 0
    # Count prime numbers until the requested time is used up (pure CPU work)
    while time.perf_counter() < deadline:
        for _ in range(200):  # check the clock only every 200 candidates
            if _is_prime(candidate):
                primes_found += 1
            candidate += 1
    elapsed = time.perf_counter() - start

    return jsonify(
        hostname=hostname(),
        execution_time=round(elapsed, 2),
        requested_seconds=seconds,
        calculation="prime numbers",
        result=primes_found,
    )


@app.get("/health")
def health():
    return jsonify(status="ok"), 200


# --------------------------------------------------------------------------- #
# Load generator mode
# --------------------------------------------------------------------------- #
def _env(name: str, cast, default=None):
    value = os.getenv(name)
    if value is None or value == "":
        if default is None:
            log.error("Missing required environment variable %s", name)
            sys.exit(1)
        return default
    try:
        return cast(value)
    except ValueError:
        log.error("Invalid value for %s: %r", name, value)
        sys.exit(1)


def _one_request(session_url: str, duration: float, timeout: float):
    import requests  # imported here so server mode does not need it at import time

    t0 = time.perf_counter()
    resp = requests.get(session_url, params={"seconds": duration}, timeout=timeout)
    resp.raise_for_status()
    data = resp.json()
    return data.get("hostname"), data.get("execution_time"), time.perf_counter() - t0


def run_load_generator() -> None:
    backend_url = _env("BACKEND_URL", str).rstrip("/")
    interval = _env("REQUEST_INTERVAL", float)
    duration = _env("COMPUTE_DURATION", float)
    concurrency = _env("CONCURRENT_REQUESTS", int)

    url = f"{backend_url}/api/compute"
    timeout = duration + 30  # generous: requests may queue behind others
    log.info(
        "Load generator started: url=%s interval=%ss duration=%ss concurrency=%s",
        url, interval, duration, concurrency,
    )

    batch = 0
    with ThreadPoolExecutor(max_workers=concurrency) as pool:
        while True:
            batch += 1
            t0 = time.perf_counter()
            futures = [pool.submit(_one_request, url, duration, timeout)
                       for _ in range(concurrency)]
            ok, failed, hosts = 0, 0, {}
            for fut in as_completed(futures):
                try:
                    host, exec_time, total = fut.result()
                    ok += 1
                    hosts[host] = hosts.get(host, 0) + 1
                    log.info("batch=%d OK host=%s exec=%.2fs total=%.2fs",
                             batch, host, exec_time or 0, total)
                except Exception as exc:  # connection errors, timeouts, HTTP 5xx
                    failed += 1
                    log.warning("batch=%d ERROR %s: %s", batch, type(exc).__name__, exc)
            log.info("batch=%d done in %.2fs ok=%d failed=%d backends=%s",
                     batch, time.perf_counter() - t0, ok, failed, hosts)
            time.sleep(interval)


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #
def main() -> None:
    mode = os.getenv("APP_MODE", "server").strip().lower()
    if mode == "server":
        port = os.getenv("PORT", "5000")
        log.info("Starting server mode on port %s (version %s)", port, APP_VERSION)
        # Replace this process with gunicorn (production WSGI server).
        # Threads keep /health responsive while /api/compute requests are running.
        os.execvp("gunicorn", [
            "gunicorn", "--bind", f"0.0.0.0:{port}",
            "--workers", os.getenv("GUNICORN_WORKERS", "2"),
            "--threads", os.getenv("GUNICORN_THREADS", "4"),
            "--timeout", "60",
            "--access-logfile", "-",
            "app:app",
        ])
    elif mode == "load-generator":
        run_load_generator()
    else:
        log.error("Unknown APP_MODE %r (expected 'server' or 'load-generator')", mode)
        sys.exit(1)


if __name__ == "__main__":
    main()
