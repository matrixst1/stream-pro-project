# StreamPro

This builds analytics tables from the raw files, runs the analytics queries, and
has a script that pushes each user's last watched video to a REST API.

The architecture, ERD, findings is in `solution.md`.

## Requirements

- Python 3.10+
- The four data files in this folder: `events.jsonl`, `users.csv`, `videos.csv`, `devices.csv`

## Setup

Create a virtual environment and install the one dependency:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install duckdb
```

The `.venv/` folder is git-ignored, so it is not part of this repo — each user
creates their own with the commands above.

## Run the pipeline + analytics

This builds all tables and prints the answers to the four questions:

```bash
python run.py
```

## Run the operational script

This command is review only (prints payloads but it doesn't send anything because it's a dry run):

```bash
python last_watched.py --dry-run
```

```bash
python last_watched_gold.py --dry-run
```

## Files

| File | What it does |
|------|--------------|
| `sql/01_transform.sql` | Builds the tables: raw load (bronze) -> clean (silver) -> analytics (gold). |
| `sql/02_analytics.sql` | The four analytics queries. |
| `run.py` | Runs both SQL files in DuckDB and prints the results. |
| `last_watched.py` | Finds each user's last watched video (from the raw log) and POSTs it to a REST API. |
| `last_watched_gold.py` | Same job, but reads from the Gold layer (`fct_events`) instead of the raw log. |
| `solution.md` | The architecture, ERD, design notes, findings. |

## How the code works

**Tables built (`01_transform.sql`):**

- `bronze_*` — raw files loaded qith no changes.
- `dim_users`, `dim_videos` — cleaned dimensions (dates parsed, junk rows and PII dropped).
- `fct_events` — one row per event.
- `fct_sessions` — one row per session, with the metrics: total watch seconds,
  hearts, likes, watched-10s / watched-30s flags, session number, device/OS.
- `fct_first_sessions` — each user's first session.

**Three rules which I assumed and implemented into the SQL:**

1. `watch_time` values are small chunks (1–5s), not a running total so watch time
   is the **SUM** of those values per session, not the max.
2. `device_os`, `app_version`, `country`, `account_id` change on every event inside a
   session, so they are read from the `session_start` row only.
3. Session order uses the `session_start` **timestamp**, not the number in
   `session_id`.

**The script (`last_watched.py`):**

- Reads `events.jsonl` once, line by line, keeping the latest `watch_time` event per
  user.
- Builds a JSON payload (`user_id`, `video_id`, `watched_at`) and POSTs it.
- Reads the token from an environment variable and refuses to send live without one.
  Use `--dry-run` to test.
