# Goodwill scrape worker (wc-beta)

Runs Goodwill scrapes for every device, so no phone, tablet or laptop needs
SSH for it. Devices drop a request file into the shared Monitor folder;
this worker (always on, in Docker) scrapes, then writes the results, an
answer and a heartbeat back there. Syncthing carries them to every device.
It also runs a schedule (default: Computers & Electronics and Guitars &
Basses, 3 pages each, every 6 hours). File format: `lite/FORMAT.md`,
"Goodwill scrapes (`goodwill/`)".

It is its own Docker project (`monitor-goodwill`, container
`monitor-app-goodwill`). It never touches the collector, wc-services or any
other container. It runs as your user, with no extra rights, and sees only
the `goodwill/` folder inside the Monitor folder.

Run only **one** worker (on wc-beta). Two would both answer the same
request.

## Install (once)

On wc-beta, in a terminal, type each line and press Enter:

```sh
mkdir -p ~/monitor-goodwill ~/Infrastructure/Monitor/goodwill
cd ~/monitor-goodwill
curl -fsSL https://codeload.github.com/williebob555-lab/monitor-app/tar.gz/refs/heads/main | tar -xz --strip-components=3 monitor-app-main/tools/goodwill-scraper
cd server
cp .env.example .env
id -u; id -g
```

The last line prints two numbers (usually `1000` and `1000`). Open `.env`
with `nano .env`. Check that `MONITOR_FOLDER` is your shared Monitor folder
(`/home/wclough/Infrastructure/Monitor` on wc-beta). Set `UID` and `GID` to
the two numbers. Then press Ctrl+O, Enter, Ctrl+X. Then:

```sh
sudo docker compose up -d --build
sudo docker compose logs --tail 20
```

The log should say `goodwill worker 1 as wc-beta`. In about a minute, the
app's Goodwill Auctions window says **wc-beta is ready** when you choose
Run scrape.

## Update

```sh
sudo sh ~/monitor-goodwill/server/update.sh
```

It fetches the newest scraper from `main`, keeps your `.env`, and rebuilds
and restarts only this container.

## Change the schedule

Edit `goodwill/schedule.json` in the Monitor folder, from any device:

```json
{"every_hours": 6, "runs": [{"category": "computers-electronics", "pages": 3}]}
```

`"every_hours": 0` turns the schedule off. A category can be a slug from the
site (`computers-electronics`) or a menu name or word (`guitars`).
`goodwill/categories.json` lists every category.

## Stop or remove

```sh
cd ~/monitor-goodwill/server && sudo docker compose down
```

The results in `goodwill/` stay where they are.
