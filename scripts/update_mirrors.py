#!/usr/bin/env python3
"""Update assets/mirrors.json from public mirror registries.

Uses only the Python standard library. The script:
1. Loads the current pool from assets/mirrors.json (base list).
2. Fetches fresh candidates from public instance registries
   (Invidious instances from api.invidius.io/instances.json; Piped has
   no public registry, so the base Piped list is used).
3. Health-checks every candidate in parallel (4-5s timeout) using a
   light API endpoint per kind (Piped: /healthcheck, Invidious:
   /api/v1/stats) and sorts live mirrors by latency.
4. Keeps the top mirrors per category (max 10) while preserving the
   verified base mirrors that are still live.
5. If any category ends up with fewer than 2 live mirrors, does not
   touch assets/mirrors.json and exits with code 0 (safety guard).

The output schema must stay compatible with MirrorsConfig in
lib/features/sources/youtube/mirrors.dart: keys schema_version,
updated_at, piped, invidious, soundcloud. Only `piped`, `invidious` and
`updated_at` are ever rewritten; every other section (`soundcloud`,
`ru_mp3_mirrors`, `audius`, `deezer`, ...) is preserved verbatim.
"""

import json
import os
import sys
import urllib.request
import urllib.error
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path
import time

BASE_DIR = Path(__file__).resolve().parent.parent
MIRRORS_PATH = Path(
    os.environ.get(
        "SPACESOUND_MIRRORS_PATH", BASE_DIR / "assets" / "mirrors.json"
    )
)

USER_AGENT = "SpaceSound-mirror-updater/1.0"
REQUEST_TIMEOUT = 5  # seconds, hard cap for each request
MAX_PER_CATEGORY = 10
MIN_PER_CATEGORY = 2

INVIDIUS_REGISTRY_URL = "https://api.invidius.io/instances.json"


def log(message):
    print(message)


DEFAULT_SOUNDCLOUD = [
    "https://corsproxy.io/?url=",
    "https://api.allorigins.win/raw?url=",
    "https://api.codetabs.com/v1/proxy?quest=",
]

# Stable mirrors first (Hitmotop, Muzika); muzofond.fm often answers 403 on
# Android and stays last. The updater never reorders or rewrites
# `ru_mp3_mirrors`, so this priority is preserved on every run.
DEFAULT_RU_MP3_MIRRORS = [
    "https://hitmotop.com",
    "https://w1.muzika.fun",
    "https://muzofond.fm",
]


def load_existing():
    """Load the raw assets/mirrors.json object, or an empty dict."""
    try:
        with open(MIRRORS_PATH, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, dict):
            return data
        log("warning: assets/mirrors.json is not an object; using defaults")
    except (OSError, ValueError) as exc:
        log(f"warning: could not load base mirrors: {exc}")
    return {}


def load_base():
    """Load the current pool from assets/mirrors.json."""
    data = load_existing()
    if not data:
        return [], [], list(DEFAULT_SOUNDCLOUD), list(DEFAULT_RU_MP3_MIRRORS)
    soundcloud = data.get("soundcloud")
    if not isinstance(soundcloud, list):
        soundcloud = list(DEFAULT_SOUNDCLOUD)
    ru_mp3 = data.get("ru_mp3_mirrors")
    if not isinstance(ru_mp3, list):
        ru_mp3 = list(DEFAULT_RU_MP3_MIRRORS)
    return (
        [url for url in data.get("piped", []) if isinstance(url, str)],
        [url for url in data.get("invidious", []) if isinstance(url, str)],
        [url for url in soundcloud if isinstance(url, str)],
        [url for url in ru_mp3 if isinstance(url, str)],
    )


def fetch_invidious_registry():
    """Fetch the Invidious instance list from api.invidius.io."""
    try:
        req = urllib.request.Request(
            INVIDIUS_REGISTRY_URL,
            headers={"User-Agent": USER_AGENT},
        )
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        if not isinstance(data, list):
            raise ValueError("registry is not a list")
        urls = []
        for entry in data:
            if not isinstance(entry, dict):
                continue
            url = entry.get("url")
            if not isinstance(url, str) or not url.startswith("https://"):
                continue
            if entry.get("api") is not True:
                continue
            urls.append(url)
        log(f"fetched {len(urls)} invidious candidates from registry")
        return urls
    except Exception as exc:
        log(f"warning: invidious registry unavailable: {exc}")
        return []


def fetch_piped_registry():
    """Piped has no public instance registry; use the base list."""
    return []


def normalize(url):
    """Normalize a mirror URL the same way MirrorsConfig._uris does."""
    trimmed = url.strip().rstrip("/")
    return trimmed


def is_https_url(url):
    try:
        from urllib.parse import urlparse

        parsed = urlparse(url)
        return parsed.scheme == "https" and bool(parsed.netloc)
    except Exception:
        return False


def check_piped(url):
    """Health check a Piped instance via its /healthcheck endpoint."""
    check_url = url + "/healthcheck"
    try:
        start = time.monotonic()
        req = urllib.request.Request(check_url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            status = resp.getcode()
            body = resp.read().decode("utf-8", errors="replace")
        elapsed = time.monotonic() - start
        if status != 200:
            return (url, None)
        if "OK" not in body and not _looks_like_json(body):
            return (url, None)
        return (url, elapsed)
    except Exception:
        return (url, None)


def check_invidious(url):
    """Health check an Invidious instance via its /api/v1/stats endpoint."""
    check_url = url + "/api/v1/stats"
    try:
        start = time.monotonic()
        req = urllib.request.Request(check_url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            status = resp.getcode()
            body = resp.read().decode("utf-8", errors="replace")
        elapsed = time.monotonic() - start
        if status != 200:
            return (url, None)
        if not _looks_like_json(body):
            return (url, None)
        return (url, elapsed)
    except Exception:
        return (url, None)


def _looks_like_json(text):
    try:
        json.loads(text)
        return True
    except (ValueError, TypeError):
        return False


def check_one(url, kind):
    if kind == "piped":
        return check_piped(url)
    return check_invidious(url)


def health_check(candidates, kind):
    """Check all candidates in parallel; return live mirrors with latency."""
    results = []
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = {
            pool.submit(check_one, url, kind): url for url in candidates
        }
        for future in futures:
            url = futures[future]
            try:
                url, elapsed = future.result()
            except Exception:
                continue
            if elapsed is not None:
                results.append((url, elapsed))
    results.sort(key=lambda item: (item[1], item[0]))
    return results


def dedup(urls):
    """Normalize, keep only HTTPS mirrors and drop duplicates."""
    seen = set()
    out = []
    for url in urls:
        cleaned = normalize(url)
        if not is_https_url(cleaned):
            log(f"skip non-HTTPS mirror: {url}")
            continue
        key = cleaned.lower()
        if key not in seen:
            seen.add(key)
            out.append(cleaned)
    return out


def select_mirrors(base, registry_candidates, kind):
    """Build the final list for one category.

    Base mirrors that are still live are kept (in base order), then the
    fastest live registry candidates are added, deduplicated and capped
    at MAX_PER_CATEGORY.
    """
    base = dedup(base)
    candidates = dedup(base + registry_candidates)
    live = health_check(candidates, kind)
    live_urls = [url for url, _ in live]
    base_live = [url for url in base if url in live_urls]
    extra = [url for url, _ in live if url not in base_live]
    final = dedup(base_live + extra)
    log(f"{kind}: {len(final)} live mirrors: {final}")
    return final[:MAX_PER_CATEGORY]


def write_mirrors(piped, invidious, soundcloud=None, ru_mp3_mirrors=None):
    """Rewrite only piped/invidious/updated_at, preserving every other key."""
    data = load_existing()
    if not data:
        data = {"schema_version": 1}
        if soundcloud is not None:
            data["soundcloud"] = soundcloud
        if ru_mp3_mirrors is not None:
            data["ru_mp3_mirrors"] = ru_mp3_mirrors
        if "soundcloud" not in data:
            data["soundcloud"] = list(DEFAULT_SOUNDCLOUD)
        if "ru_mp3_mirrors" not in data:
            data["ru_mp3_mirrors"] = list(DEFAULT_RU_MP3_MIRRORS)
    data.setdefault("schema_version", 1)
    data["updated_at"] = datetime.now(timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%SZ"
    )
    data["piped"] = piped
    data["invidious"] = invidious
    with open(MIRRORS_PATH, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")


def main():
    base_piped, base_invidious, soundcloud, ru_mp3_mirrors = load_base()
    registry_invidious = fetch_invidious_registry()
    # Piped has no public registry; the base list is the candidate pool.
    registry_piped = fetch_piped_registry()

    new_piped = select_mirrors(base_piped, registry_piped, "piped")
    new_invidious = select_mirrors(base_invidious, registry_invidious, "invidious")

    # Safety guard: every category must keep at least MIN_PER_CATEGORY
    # live mirrors; otherwise do not touch the file.
    for kind, final in (("piped", new_piped), ("invidious", new_invidious)):
        if len(final) < MIN_PER_CATEGORY:
            log(
                f"warning: only {len(final)} live {kind} mirrors; "
                "refusing to update assets/mirrors.json"
            )
            return 0

    # Only update updated_at when the actual list changed.
    changed = new_piped != dedup(base_piped) or new_invidious != dedup(base_invidious)
    if changed:
        write_mirrors(new_piped, new_invidious, soundcloud, ru_mp3_mirrors)
        log(f"updated assets/mirrors.json ({len(new_piped)} piped, "
            f"{len(new_invidious)} invidious, "
            f"{len(soundcloud)} soundcloud proxies and "
            f"{len(ru_mp3_mirrors)} ru_mp3 mirrors preserved)")
    else:
        log("assets/mirrors.json unchanged; no write")
    return 0


if __name__ == "__main__":
    sys.exit(main())
