# Goodwill Auctions on a room monitor

The desktop runs Claude's standalone [Goodwill scraper](https://github.com/williebob555-lab/monitor-app/pull/153) over the existing SSH connection. Pick an allowed computer with a tailnet address, select a category and confirm **Run scrape**. The app shows the first page returned by the computer, with the approximate ending in UTC. Select a title to view the listing. A failed scrape keeps the previous report.

## Set up one scraper computer

On a Linux computer already reachable through Monitor App's Terminal, install the standalone scraper from the linked pull request and initialize its Python environment. Save [monitor-goodwill](monitor-goodwill) beside **goodwill_scraper.py** and add it to the SSH account's command path:

    cd /path/to/goodwill-scraper
    python3 -m venv .venv
    .venv/bin/pip install -r requirements.txt
    .venv/bin/playwright install chromium
    chmod +x monitor-goodwill
    sudo ln -s "$PWD/monitor-goodwill" /usr/local/bin/monitor-goodwill

If the computer has yet to publish or verify its SSH host key, use Terminal on that computer's room monitor to verify the fingerprint. The command accepts only the three categories offered by the app and returns a single JSON page. Its temporary exports are removed once it finishes.

Deal Sorter copies the current listings and a review prompt to the clipboard. Open ChatGPT and paste them with your budget or equipment needs when ready.
