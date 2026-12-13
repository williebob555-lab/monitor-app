# Goodwill auction scraper

Standalone tool (to be wired into Monitor App later) that reads
[shopgoodwill.com](https://shopgoodwill.com) listings for one category and
saves, for every item: **title, current price, bids, time left, approximate
end time, Buy It Now flag and the item link**. It turns pages until the last
one (or the page limit you give).

No API: it opens the real site in a browser (Playwright, headless by default)
and reads the same page elements you see with Inspect:

| Data | Page element |
| --- | --- |
| Category list | header menu `li.nav-item-category .dropdown-menu a[href^="categories/"]` |
| One listing | `.feat-item` card |
| Title + link | `a.feat-item_name` (`title`, `href="/item/<id>"`) |
| Price | `.feat-item_price` |
| Bids / time left | `.feat-item_bottom li` ("Bids: 9", "Time remaining: 1d 3h") |
| Paging | `?p=N` on the category URL; stops when `button.p-paginator-next` is disabled |

## Run it (Windows)

Double-click `run.bat`, or in a terminal in this folder:

```
run.bat                         # shows every category, type a number or a word
run.bat guitars --pages 3       # Guitars & Basses, first 3 pages (120 items)
run.bat amplifiers --pages all  # every page of Amplifiers & Effects
run.bat --list                  # just print the categories
run.bat computers-electronics   # a whole group, by its site slug
run.bat music --show-browser    # watch it work
```

First run makes a `.venv` folder and installs Playwright (needs Python 3 from
python.org). It uses Edge, which Windows already has, so no browser download.
Linux: `./run.sh` with the same options.

Results print on screen and land in `goodwill-output\<category>-<date-time>.csv`
(opens in Excel) and `.json`.

## On the server, for every device (no SSH)

`goodwill_worker.py` runs this scraper on wc-beta in Docker and answers
requests that any device writes into the shared Monitor folder. The app's
Goodwill Auctions window uses it. Setup and update steps:
[server/README.md](server/README.md).

## Notes

- `time_left` is what the site shows when captured; `ends_approx_utc` is
  capture time + time left (accurate to the shown unit).
- Pages are read about 1.5 s apart (`--delay`) to stay polite to the site.
- Listings shift while paging (items end, new ones list), so repeats are skipped
  by item id.
- From code: `list_categories(page)`, `find_category(cats, word)` and
  `scrape_category(page, slug, max_pages)`.
