#!/usr/bin/env python3
"""Same job as last_watched.py but the source is the analytics warehouse instead of the raw log.

The reason for building this: the operational job and the analytics use the same definition of "watched" and
the same cleaned model.

It reuses all functions from last_watched.py, so the 
only real difference between the two scripts is where the data comes from.

    python last_watched_gold.py --dry-run
"""
from __future__ import annotations
import argparse, os, sys
import duckdb
from last_watched import send_all, API_TOKEN

HERE = os.path.dirname(os.path.abspath(__file__))

LAST_WATCHED_SQL = """
SELECT user_id, video_id, event_ts
FROM (
    SELECT user_id, video_id, event_ts,
           ROW_NUMBER() OVER (PARTITION BY user_id ORDER BY event_ts DESC) AS rn
    FROM fct_events
    WHERE event_name = 'watch_time'
)
WHERE rn = 1
ORDER BY user_id
"""


def last_watched_from_warehouse() -> dict:
    os.chdir(HERE)
    con = duckdb.connect()
    con.execute(open("sql/01_transform.sql").read())
    rows = con.execute(LAST_WATCHED_SQL).fetchall()
    # shape rows like the raw version
    return {uid: {"video_id": vid, "timestamp": ts.isoformat()} for uid, vid, ts in rows}


def main() -> int:
    ap = argparse.ArgumentParser(description="Push last watched video, sourced from the Gold layer.")
    ap.add_argument("--dry-run", action="store_true", help="print payloads, send nothing")
    ap.add_argument("--limit", type=int, default=None, help="process only N users")
    args = ap.parse_args()

    if not args.dry_run and not API_TOKEN:
        sys.exit("Set STREAMPRO_API_TOKEN to send for real, or use --dry-run to preview.")

    return send_all(last_watched_from_warehouse(), args.dry_run, args.limit)


if __name__ == "__main__":
    raise SystemExit(main())
