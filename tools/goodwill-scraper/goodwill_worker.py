#!/usr/bin/env python3
"""Goodwill scrape worker: runs scrapes for any device, through files.

Runs on one always-on computer (wc-beta, in Docker: server/). Every device
asks and reads through the shared Monitor folder, so no device needs SSH:

    goodwill/requests/<id>.json   a device asks:   {"id", "category", "pages", "from", "t"}
    goodwill/answers/<id>.json    this answers:    {"id", "by", "t", "ok", "file", "count", "category", "error"?}
    goodwill/results/<slug>-<stamp>.json/.csv     the listings (same rows as goodwill_scraper.py)
    goodwill/status.json          heartbeat + what it is doing now (rewritten every minute)
    goodwill/categories.json      the site's category menu (refreshed daily)
    goodwill/schedule.json        scheduled scrapes: {"every_hours", "runs": [{"category", "pages"}]}

Format details: lite/FORMAT.md, "Goodwill scrapes (goodwill/)".
"""
from __future__ import annotations

import json
import os
import re
import secrets
import signal
import socket
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from playwright.sync_api import sync_playwright

import goodwill_scraper as gs

VERSION = "1"
POLL_S = 10                 # look for new requests this often
HEARTBEAT_S = 60            # rewrite status.json at least this often
REQUEST_MAX_AGE_S = 2 * 86400
BAD_FILE_GRACE_S = 600      # a request that won't parse this long is answered "error"
KEEP_RESULTS = 40           # newest result sets kept in results/
CATEGORIES_MAX_AGE_S = 86400
MAX_PAGES = 60              # "all" and big numbers stop here (2,400 listings)
ID_RE = re.compile(r"^[A-Za-z0-9_-]{6,64}$")
CATEGORY_RE = re.compile(r"^[A-Za-z0-9 &'/,.()-]{1,80}$")
DEFAULT_SCHEDULE = {
    "every_hours": 6,
    "runs": [
        {"category": "computers-electronics", "pages": 3},
        {"category": "guitars-basses", "pages": 3},
    ],
}

_stop = False


def now_s() -> int:
    return int(time.time())


def iso(t: float | None = None) -> str:
    return datetime.fromtimestamp(t or time.time(), timezone.utc).replace(microsecond=0).isoformat()


def log(msg: str) -> None:
    print(f"{iso()} {msg}", flush=True)


def write_json(path: Path, data) -> None:
    """Atomic: a reader (or Syncthing) never sees half a file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{secrets.token_hex(4)}.tmp")
    tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, path)


def read_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def is_sync_junk(name: str) -> bool:
    """Syncthing temp files, conflict copies and our own temp files."""
    return name.startswith(".") or name.startswith("~syncthing~") or ".sync-conflict-" in name


class Worker:
    def __init__(self, root: Path, me: str):
        self.dir = root / "goodwill"
        self.me = me
        self.started = now_s()
        self.state = "idle"
        self.current: dict | None = None
        self.last: dict | None = None
        self.last_heartbeat = 0
        self.categories: list[dict] = []
        old = read_json(self.dir / "status.json") or {}
        # Keep the schedule's clock across restarts (only if it was ours).
        self.last_scheduled = old.get("lastScheduledT", 0) if old.get("by") == me else 0
        self.last = old.get("last") if old.get("by") == me else None
        for sub in ("requests", "answers", "results"):
            (self.dir / sub).mkdir(parents=True, exist_ok=True)
        if not (self.dir / "schedule.json").exists():
            write_json(self.dir / "schedule.json", DEFAULT_SCHEDULE)

    # -- status -------------------------------------------------------------

    def status(self, force: bool = False) -> None:
        if not force and now_s() - self.last_heartbeat < HEARTBEAT_S:
            return
        sched = self.schedule()
        nxt = self.last_scheduled + int(sched["every_hours"] * 3600) if sched["every_hours"] > 0 else None
        write_json(self.dir / "status.json", {
            "v": 1, "by": self.me, "version": VERSION, "t": now_s(), "started": self.started,
            "next": HEARTBEAT_S, "state": self.state, "current": self.current, "last": self.last,
            "lastScheduledT": self.last_scheduled, "nextScheduledT": nxt,
            "queued": len(self.pending()),
        })
        self.last_heartbeat = now_s()

    # -- inputs -------------------------------------------------------------

    def schedule(self) -> dict:
        s = read_json(self.dir / "schedule.json")
        if not isinstance(s, dict):
            return {"every_hours": 0, "runs": []}
        try:
            every = max(0.0, float(s.get("every_hours", 0)))
        except (TypeError, ValueError):
            every = 0.0
        runs = [r for r in s.get("runs", []) if isinstance(r, dict) and isinstance(r.get("category"), str)]
        return {"every_hours": every, "runs": runs}

    def pending(self) -> list[tuple[Path, dict | None]]:
        out = []
        for p in sorted((self.dir / "requests").glob("*.json")):
            if is_sync_junk(p.name) or (self.dir / "answers" / p.name).exists():
                continue
            out.append((p, read_json(p)))
        return out

    # -- work ---------------------------------------------------------------

    def answer(self, rid: str, **fields) -> None:
        write_json(self.dir / "answers" / f"{rid}.json", {"id": rid, "by": self.me, "t": now_s(), **fields})

    def handle_requests(self, pw) -> None:
        for path, req in self.pending():
            rid = path.stem
            if not ID_RE.match(rid):
                continue
            age = time.time() - path.stat().st_mtime
            if not isinstance(req, dict):
                if age > BAD_FILE_GRACE_S:  # not just half-synced: it is broken
                    self.answer(rid, ok=False, error="The request file is not valid JSON.")
                continue
            t = req.get("t") if isinstance(req.get("t"), (int, float)) else 0
            if now_s() - t > REQUEST_MAX_AGE_S:
                self.answer(rid, ok=False, error="The request is older than 2 days.")
                continue
            self.run(pw, rid, req.get("category"), req.get("pages"), asked_by=str(req.get("from") or "?"))
            if _stop:
                return

    def handle_schedule(self, pw) -> None:
        s = self.schedule()
        if s["every_hours"] <= 0 or not s["runs"]:
            return
        if now_s() - self.last_scheduled < s["every_hours"] * 3600:
            return
        self.last_scheduled = now_s()
        for r in s["runs"]:
            self.run(pw, None, r.get("category"), r.get("pages", 1), asked_by="schedule")
            if _stop:
                return

    def ensure_categories(self, page) -> None:
        f = self.dir / "categories.json"
        cached = read_json(f)
        if isinstance(cached, dict) and now_s() - cached.get("t", 0) < CATEGORIES_MAX_AGE_S and cached.get("categories"):
            self.categories = cached["categories"]
            return
        cats = gs.list_categories(page)
        if cats:
            self.categories = cats
            write_json(f, {"by": self.me, "t": now_s(), "categories": cats})

    def run(self, pw, rid: str | None, category, pages, asked_by: str) -> None:
        """One scrape. rid=None for scheduled runs (no answer file)."""
        def fail(msg: str) -> None:
            log(f"scrape {category!r} for {asked_by}: {msg}")
            self.last = {"id": rid, "category": category, "ok": False, "error": msg, "t": now_s(), "from": asked_by}
            if rid:
                self.answer(rid, ok=False, error=msg, category=category)
            self.status(force=True)

        if not isinstance(category, str) or not CATEGORY_RE.match(category.strip()):
            return fail("Say which category (a name like guitars, or a slug like computers-electronics).")
        p = str(pages if pages is not None else 1).strip().lower()
        if p == "all":
            max_pages = MAX_PAGES
        elif p.isdigit() and int(p) >= 1:
            max_pages = min(int(p), MAX_PAGES)
        else:
            return fail(f"Pages must be a number or 'all', not {pages!r}.")

        self.state = "running"
        self.current = {"id": rid, "category": category, "pages": max_pages, "page": 0, "count": 0,
                        "started": now_s(), "from": asked_by}
        self.status(force=True)
        browser = None
        try:
            browser = gs.open_browser(pw, show=False)
            page = browser.new_page(viewport={"width": 1400, "height": 900})
            self.ensure_categories(page)
            match, hits = gs.find_category(self.categories, category)
            if not match:
                names = ", ".join(c["name"] for c in hits[:8])
                return fail(f"'{category}' matches {len(hits)} categories: {names}" if hits
                            else f"No category matches '{category}'.")
            self.current.update(category=match["slug"], name=match["name"], group=match["group"])

            def progress(n, rows, summary):
                self.current.update(page=n, count=self.current["count"] + len(rows), summary=summary)
                self.status(force=True)

            log(f"scrape {match['slug']} ({max_pages} pages) for {asked_by}")
            rows = gs.scrape_category(page, match["slug"], max_pages, on_page=progress)
            csv_path, json_path = gs.save(rows, match["slug"], self.dir / "results")
            self.last = {"id": rid, "category": match["slug"], "name": match["name"], "ok": True,
                         "file": json_path.name, "csv": csv_path.name, "count": len(rows),
                         "pages": self.current["page"], "t": now_s(), "from": asked_by}
            if rid:
                self.answer(rid, ok=True, category=match["slug"], name=match["name"], file=json_path.name,
                            csv=csv_path.name, count=len(rows), pages=self.current["page"])
            log(f"saved {len(rows)} listings to {json_path.name}")
        except Exception as e:  # the site, the browser or the disk: say so, keep running
            fail(f"{type(e).__name__}: {e}".splitlines()[0][:300])
        finally:
            if browser:
                try:
                    browser.close()
                except Exception:
                    pass
            self.state = "idle"
            self.current = None
            self.status(force=True)

    # -- housekeeping -------------------------------------------------------

    def prune(self) -> None:
        cutoff = time.time() - REQUEST_MAX_AGE_S
        for sub in ("requests", "answers"):
            for p in (self.dir / sub).glob("*.json"):
                try:
                    if p.stat().st_mtime < cutoff:
                        p.unlink()
                except OSError:
                    pass
        sets = sorted((self.dir / "results").glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
        for old in sets[KEEP_RESULTS:]:
            for p in (old, old.with_suffix(".csv")):
                try:
                    p.unlink()
                except OSError:
                    pass

    def loop(self) -> None:
        log(f"goodwill worker {VERSION} as {self.me}, folder {self.dir}")
        self.status(force=True)
        with sync_playwright() as pw:
            last_prune = 0
            while not _stop:
                self.handle_requests(pw)
                if not _stop:
                    self.handle_schedule(pw)
                if now_s() - last_prune > 3600:
                    self.prune()
                    last_prune = now_s()
                self.status()
                for _ in range(POLL_S):
                    if _stop:
                        break
                    time.sleep(1)
        self.state = "stopped"
        self.status(force=True)


def main() -> None:
    def stop(*_):
        global _stop
        _stop = True
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    folder = os.environ.get("MONITOR_FOLDER") or (sys.argv[1] if len(sys.argv) > 1 else "")
    if not folder or not Path(folder).is_dir():
        sys.exit("Give the shared Monitor folder: MONITOR_FOLDER=/path or as the first argument.")
    me = os.environ.get("MONITOR_NAME") or socket.gethostname()
    Worker(Path(folder), me).loop()


if __name__ == "__main__":
    main()
