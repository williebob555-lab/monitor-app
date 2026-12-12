#!/usr/bin/env sh
# Updates the Goodwill worker to the newest code on main and restarts it.
# Run from anywhere:  sh ~/monitor-goodwill/update.sh
# It replaces only the scraper files in this folder, keeps .env, and rebuilds
# only the monitor-app-goodwill container.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://codeload.github.com/williebob555-lab/monitor-app/tar.gz/refs/heads/main \
  | tar -xz -C "$tmp" --strip-components=3 monitor-app-main/tools/goodwill-scraper
for f in goodwill_scraper.py goodwill_worker.py; do cp "$tmp/$f" "$here/../$f"; done
for f in Dockerfile compose.yaml update.sh README.md; do cp "$tmp/server/$f" "$here/$f"; done
cd "$here"
docker compose build --pull goodwill
docker compose up -d goodwill
docker compose ps goodwill
