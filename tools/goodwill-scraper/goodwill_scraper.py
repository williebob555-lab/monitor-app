#!/usr/bin/env python3
"""Goodwill auction scraper (shopgoodwill.com).

Opens the real site in a browser (Playwright), lets you pick a category,
then walks its pages and captures for every listing:
title, current price, bids, time left, approximate end time and the item link.

No site API is used: it reads the same page elements you see with
"Inspect" in the browser. Results print to the screen and are saved as
CSV + JSON in ./goodwill-output/.

Usage:
    python goodwill_scraper.py                     # pick a category from a list
    python goodwill_scraper.py --list              # just print the categories
    python goodwill_scraper.py music --pages 3     # by name, slug or list number
    python goodwill_scraper.py "guitars" --pages all --show-browser

From other code:
    from goodwill_scraper import list_categories, scrape_category
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import re
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from playwright.sync_api import Browser, Page, sync_playwright

BASE = os.environ.get("GOODWILL_BASE", "https://shopgoodwill.com")  # override only for tests
SITE_TIMEOUT_MS = 30_000

# ---------------------------------------------------------------------------
# Page readers. These run inside the page, like the Inspect console.
# ---------------------------------------------------------------------------

# Header menu: li.nav-item-category > .dropdown-menu > ul > li (group)
#   group link is either a category itself (href categories/x) or a heading
#   with sub-links in a nested ul.
CATEGORIES_JS = r"""
() => {
  const out = [];
  const seen = new Set();
  const add = (group, a) => {
    const href = (a.getAttribute('href') || '').replace(/^\//, '');
    const m = href.match(/^categories\/([a-z0-9-]+)$/i);
    if (!m || seen.has(m[1])) return;
    seen.add(m[1]);
    out.push({ group, name: a.textContent.trim(), slug: m[1] });
  };
  document.querySelectorAll('li.nav-item-category .dropdown-menu > ul > li').forEach(li => {
    const head = li.querySelector(':scope > a');
    if (!head) return;
    const group = head.textContent.trim();
    const subs = li.querySelectorAll(':scope ul a');
    if (subs.length) subs.forEach(a => add(group, a));
    else add(group, head);
  });
  return out;
}
"""

# One listing card = .feat-item (inside app-home-product-items).
ITEMS_JS = r"""
() => {
  const text = el => (el ? el.textContent.replace(/\s+/g, ' ').trim() : '');
  const items = [...document.querySelectorAll('.feat-item')].map(card => {
    const a = card.querySelector('a.feat-item_name');
    if (!a) return null;
    const lis = [...card.querySelectorAll('.feat-item_bottom li')].map(text);
    const timeLi = lis.find(t => t.startsWith('Time remaining:')) || '';
    const bidsLi = lis.find(t => t.startsWith('Bids:')) || '';
    return {
      item_id: a.id || (a.getAttribute('href') || '').split('/').pop(),
      title: a.getAttribute('title') || text(a),
      price: text(card.querySelector('.feat-item_price')),
      bids: bidsLi.replace('Bids:', '').trim(),
      time_left: timeLi.replace('Time remaining:', '').trim(),
      buy_it_now: lis.some(t => t === 'Buy It Now'),
      url: new URL(a.getAttribute('href'), location.origin).href,
    };
  }).filter(Boolean);
  const next = document.querySelector('button.p-paginator-next');
  const info = text(document.querySelector('.p-paginator-left-content'));
  const m = info.match(/of\s+([\d,]+)\s+entries/i);
  return {
    items,
    summary: info,
    total: m ? parseInt(m[1].replace(/,/g, ''), 10) : null,
    has_next: !!next && !next.disabled && !next.classList.contains('p-disabled'),
  };
}
"""

# ---------------------------------------------------------------------------


def parse_time_left(s: str) -> timedelta | None:
    """'1d 3h', '5h 12m', '1m 23s' -> timedelta. None if unreadable."""
    parts = re.findall(r"(\d+)\s*([dhms])", s or "")
    if not parts:
        return None
    unit = {"d": "days", "h": "hours", "m": "minutes", "s": "seconds"}
    return timedelta(**{unit[u]: int(n) for n, u in parts})


def parse_price(s: str) -> float | None:
    m = re.search(r"[\d,]+(?:\.\d+)?", s or "")
    return float(m.group(0).replace(",", "")) if m else None


def open_browser(pw, show: bool) -> Browser:
    # Prefer a browser already on the machine (Edge on Windows, then Chrome),
    # so no extra download is needed; fall back to Playwright's Chromium.
    for channel in ("msedge", "chrome", None):
        try:
            return pw.chromium.launch(headless=not show, channel=channel) if channel \
                else pw.chromium.launch(headless=not show)
        except Exception:
            continue
    sys.exit("No browser found. Run:  python -m playwright install chromium")


def _wait_for_listings(page: Page) -> None:
    """Wait until listing cards (or an empty-result paginator) are on screen."""
    page.wait_for_selector(".feat-item a.feat-item_name, .p-paginator-left-content",
                           timeout=SITE_TIMEOUT_MS)
    # Cards render in a burst; wait until the count stops changing.
    last, stable = -1, 0
    for _ in range(20):
        n = page.locator(".feat-item").count()
        stable = stable + 1 if n == last and n > 0 else 0
        if stable >= 2:
            break
        last = n
        page.wait_for_timeout(250)


def list_categories(page: Page) -> list[dict]:
    page.goto(f"{BASE}/home", wait_until="domcontentloaded", timeout=SITE_TIMEOUT_MS)
    # The menu renders empty first and fills in a moment later: wait for real links.
    page.wait_for_selector("li.nav-item-category a[href^='categories/']", state="attached",
                           timeout=SITE_TIMEOUT_MS)
    return page.evaluate(CATEGORIES_JS)


def scrape_category(page: Page, slug: str, max_pages: int | None = None,
                    delay_s: float = 1.5, on_page=None) -> list[dict]:
    """Scrape every listing of one category, page by page.

    max_pages=None means keep going until the last page.
    on_page(page_no, rows, summary) is called after each page (for progress).
    """
    rows: list[dict] = []
    seen: set[str] = set()
    page_no = 1
    while True:
        url = f"{BASE}/categories/{slug}" + (f"?p={page_no}" if page_no > 1 else "")
        page.goto(url, wait_until="domcontentloaded", timeout=SITE_TIMEOUT_MS)
        _wait_for_listings(page)
        data = page.evaluate(ITEMS_JS)
        now = datetime.now(timezone.utc)
        new_rows = []
        for it in data["items"]:
            if it["item_id"] in seen:   # listings shift while paging; skip repeats
                continue
            seen.add(it["item_id"])
            left = parse_time_left(it["time_left"])
            it.update(
                page=page_no,
                price_value=parse_price(it["price"]),
                ends_approx_utc=(now + left).replace(microsecond=0).isoformat() if left else "",
                captured_utc=now.replace(microsecond=0).isoformat(),
                category=slug,
            )
            new_rows.append(it)
        rows.extend(new_rows)
        if on_page:
            on_page(page_no, new_rows, data["summary"])
        if not data["items"] or not data["has_next"]:
            break
        if max_pages is not None and page_no >= max_pages:
            break
        page_no += 1
        time.sleep(delay_s)  # be polite to the site
    return rows


# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

FIELDS = ["title", "price", "bids", "time_left", "ends_approx_utc", "buy_it_now",
          "url", "item_id", "price_value", "page", "category", "captured_utc"]


SLUG_RE = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)+")


def find_category(cats: list[dict], wanted: str) -> tuple[dict | None, list[dict]]:
    """Resolve a number, name, slug or search word.

    Returns (match, candidates): match is set when exactly one fits; otherwise
    candidates lists what the word matched (empty when nothing did).
    """
    wanted = wanted.strip()
    if wanted.isdigit() and 1 <= int(wanted) <= len(cats):
        return cats[int(wanted) - 1], []
    w = wanted.lower()
    exact = [c for c in cats if w in (c["slug"].lower(), c["name"].lower())]
    if exact:
        return exact[0], []
    # A whole group (e.g. computers-electronics) is not a menu link, but the
    # site serves it at categories/<slug>; take a slug-looking value as-is.
    if SLUG_RE.fullmatch(w):
        return {"group": "(by slug)", "name": wanted, "slug": w}, []
    hits = [c for c in cats if w in c["name"].lower() or w in c["slug"] or w in c["group"].lower()]
    return (hits[0], []) if len(hits) == 1 else (None, hits)


def pick_category(cats: list[dict], wanted: str | None) -> dict:
    def show(items):
        group = None
        for c in items:
            if c["group"] != group:
                group = c["group"]
                print(f"\n  {group}")
            print(f"    {cats.index(c) + 1:>3}. {c['name']}  ({c['slug']})")

    while True:
        if not wanted:
            show(cats)
            wanted = input("\nCategory number, name or slug (or part of a name to search): ").strip()
            continue
        match, hits = find_category(cats, wanted)
        if match:
            return match
        if not hits:
            print(f"No category matches '{wanted}'.")
        else:
            print(f"'{wanted}' matches {len(hits)} categories:")
            show(hits)
        if not sys.stdin.isatty():
            sys.exit("Be more specific.")
        wanted = input("\nPick a number (or type another word): ").strip()


def save(rows: list[dict], slug: str, out_dir: Path) -> tuple[Path, Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    csv_path = out_dir / f"{slug}-{stamp}.csv"
    json_path = out_dir / f"{slug}-{stamp}.json"
    with csv_path.open("w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)
    json_path.write_text(json.dumps(rows, indent=2, ensure_ascii=False), encoding="utf-8")
    return csv_path, json_path


def main() -> None:
    ap = argparse.ArgumentParser(description="Scrape shopgoodwill.com listings for a category.")
    ap.add_argument("category", nargs="?", help="category number, name or slug (asks if left out)")
    ap.add_argument("--pages", default="1",
                    help="how many pages to read (40 items each), or 'all'. Default 1")
    ap.add_argument("--list", action="store_true", help="print the categories and exit")
    ap.add_argument("--show-browser", action="store_true", help="show the browser window")
    ap.add_argument("--out", default="goodwill-output", help="folder for the CSV/JSON files")
    ap.add_argument("--delay", type=float, default=1.5, help="seconds between pages")
    args = ap.parse_args()

    max_pages = None if args.pages.lower() == "all" else max(1, int(args.pages))

    with sync_playwright() as pw:
        browser = open_browser(pw, args.show_browser)
        page = browser.new_page(viewport={"width": 1400, "height": 900})
        print("Loading categories...")
        cats = list_categories(page)
        if not cats:
            sys.exit("Could not read the category menu (did the site change?).")
        if args.list:
            for i, c in enumerate(cats, 1):
                print(f"{i:>3}. {c['group']} > {c['name']}  ({c['slug']})")
            return
        cat = pick_category(cats, args.category)
        print(f"\nScraping {cat['group']} > {cat['name']} "
              f"({'all pages' if max_pages is None else f'{max_pages} page(s)'})")

        def progress(n, rows, summary):
            print(f"\n--- page {n}: {summary} ---")
            for r in rows:
                print(f"  {r['price']:>10}  {r['time_left']:>8}  bids {r['bids'] or '-':>3}  "
                      f"{r['title'][:70]}\n{'':14}{r['url']}")

        rows = scrape_category(page, cat["slug"], max_pages, args.delay, progress)
        browser.close()

    csv_path, json_path = save(rows, cat["slug"], Path(args.out))
    print(f"\n{len(rows)} listings saved:\n  {csv_path.resolve()}\n  {json_path.resolve()}")


if __name__ == "__main__":
    main()
