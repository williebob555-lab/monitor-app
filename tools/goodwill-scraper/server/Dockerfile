# syntax=docker/dockerfile:1
# Goodwill scrape worker for an always-on Linux server (wc-beta). It answers
# scrape requests that any device drops into the shared Monitor folder, runs
# the schedule, and writes results + a heartbeat back there. Steps: README.md.
# Microsoft's Playwright image: Python, Chromium and its libraries, pinned.
FROM mcr.microsoft.com/playwright/python:v1.66.0-noble

RUN pip install --no-cache-dir playwright==1.66.0
WORKDIR /app
COPY goodwill_scraper.py goodwill_worker.py ./
ENV PYTHONUNBUFFERED=1 MONITOR_FOLDER=/monitor
ENTRYPOINT ["python", "/app/goodwill_worker.py"]
