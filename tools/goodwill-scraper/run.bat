@echo off
rem Goodwill scraper launcher for Windows. First run sets up a private Python env.
cd /d "%~dp0"
if not exist .venv (
  echo Setting up (first run only^)...
  py -3 -m venv .venv || python -m venv .venv || (echo Python 3 is needed: https://www.python.org/downloads/ & pause & exit /b 1)
  .venv\Scripts\python -m pip install -q -r requirements.txt
)
.venv\Scripts\python goodwill_scraper.py %*
pause
