#!/usr/bin/env python3
"""For each user, find the last video they watched and POST it to the app's
REST service ("last watched video").

Source here is the raw event log. There's a second version,
last_watched_gold.py, that reads the same thing from the analytics warehouse
instead so you can compare the two approaches.

    python last_watched.py --dry-run
"""
from __future__ import annotations
import argparse, json, os, sys
from datetime import datetime

EVENTS_FILE = os.path.join(os.path.dirname(__file__), "events.jsonl")
API_URL     = os.environ.get("STREAMPRO_API_URL", "https://api.streampro.example/v1/users/{user_id}/last-watched")
API_TOKEN   = os.environ.get("STREAMPRO_API_TOKEN")
TIMEOUT_S   = 10


def last_watched_per_user(path: str) -> dict:
    """Most recent watch_time event per user, in one pass over the file.

    Only watch_time counts as "watched" — session_start just means the app
    was opened. We read line by line so a huge log never has to fit in memory.
    """
    latest: dict = {}
    with open(path) as f:
        for line in f:
            e = json.loads(line)
            if e.get("event_name") != "watch_time":
                continue
            uid = e["user_id"]
            # timestamps are strings in the log, so parse before comparing
            if uid not in latest or datetime.fromisoformat(e["timestamp"]) > datetime.fromisoformat(latest[uid]["timestamp"]):
                latest[uid] = e
    return dict(sorted(latest.items()))


def build_payload(user_id: str, event: dict) -> dict:
    return {
        "user_id": user_id,
        "video_id": event["video_id"],
        "watched_at": event["timestamp"],
        "source": "batch.last_watched",
    }


def post_update(user_id: str, payload: dict, dry_run: bool):
    if dry_run:
        return 0, "dry-run"
    import urllib.request, urllib.error
    headers = {"Content-Type": "application/json"}
    if API_TOKEN:
        headers["Authorization"] = f"Bearer {API_TOKEN}"
    req = urllib.request.Request(API_URL.format(user_id=user_id),
                                 data=json.dumps(payload).encode(),
                                 headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_S) as resp:
            return resp.status, resp.read().decode()[:200]
    except urllib.error.HTTPError as ex:
        return ex.code, ex.reason
    except Exception as ex:          # network down, timeout, etc. — keep going
        return -1, str(ex)


def send_all(users: dict, dry_run: bool, limit: int | None = None) -> int:
    """Send one update per user. Shared by both source versions."""
    ok = fail = 0
    for i, (uid, ev) in enumerate(users.items()):
        if limit and i >= limit:
            break
        payload = build_payload(uid, ev)
        status, msg = post_update(uid, payload, dry_run)
        good = dry_run or 200 <= status < 300
        ok += good; fail += (not good)
        print(f"{uid:8} -> video {payload['video_id']:9} @ {payload['watched_at']}  [{status}] {msg}")
    print(f"\nDone. users={len(users)} ok={ok} failed={fail}")
    return 0 if fail == 0 else 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Push each user's last watched video to the REST API.")
    ap.add_argument("--dry-run", action="store_true", help="print payloads, send nothing")
    ap.add_argument("--limit", type=int, default=None, help="process only N users")
    args = ap.parse_args()

    if not args.dry_run and not API_TOKEN:
        sys.exit("Set STREAMPRO_API_TOKEN to send for real, or use --dry-run to preview.")

    return send_all(last_watched_per_user(EVENTS_FILE), args.dry_run, args.limit)


if __name__ == "__main__":
    raise SystemExit(main())
