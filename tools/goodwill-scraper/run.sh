#!/usr/bin/env sh
# Goodwill scraper launcher for Linux. First run sets up a private Python env.
cd "$(dirname "$0")"
if [ ! -d .venv ]; then
  python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt || exit 1
  .venv/bin/python -m playwright install chromium || true
fi
exec .venv/bin/python goodwill_scraper.py "$@"
