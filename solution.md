# StreamPro Assignment - Solution

This takes the four raw files and turns them into analytics tables, answers the
business questions in SQL, and includes a Python script for the operational use
case. Everything was built and tested against the real data with DuckDB, so the
code in `sql/` and `last_watched.py` runs as-is and produces the results below.

See [README.md](README.md) for how to run it.

## 1. Data Flow & Architecture

I used a medallion architecture (Bronze -> Silver -> Gold). Each layer has one job.

<img src="architecture-flow.png" alt="Data Flow & Architecture" width="100%">

| Layer | Purpose |
|-------|---------|
| **Bronze** | Land raw files unchanged. |
| **Silver** | Fix types (dates), drop junk rows and PII columns. One clean event table. |
| **Gold** | Analytics star schema. `fct_sessions` is what Product queries. |
| **Serving** | Dashboards read Gold; `last_watched.py` pushes data back to an app API. |

## 2. Data Model (ERD)

![Data Model ERD](StreamPro%20assignment%20-%20ERD%20diagram.png)

Live ERD (interactive relationships): https://dbdiagram.io/d/StreamPro-assignment-ERD-diagram-6a3941579340ecc065ecf921

**Design decisions**

- **Grain.** `fct_sessions` has one row per session; `fct_events` keeps one row per
  raw event for drill-down. Two fact tables at two levels of detail, both sharing
  the same dimensions.
- **Facts vs dimensions.** `users` and `videos` are dimensions - they describe *who*
  and *what*. Sessions and events are facts - the measurable things that happen.
- **`devices.csv` is not joined in.** It has no key linking it to the events, so
  there is no reliable way to connect a device row to a session. I keep it as a
  reference lookup, not part of the star.
- **Assumptions.** There is no `first_login` event in the logs, so I use each user's
  `signup_date` (or first session) as the start of the journey. I drop `account_id`
  because it changes randomly within a session and can't identify a real account
  (see finding #2).

## 3. Transformation

See `sql/01_transform.sql`. It builds Bronze -> Silver -> Gold. The three rules below
are baked into it.

## 4. Analytics

See `sql/02_analytics.sql`. Results on this dataset:

| # | Question | Answer |
|---|----------|--------|
| Q1 | % of new users reaching ≥30s in their first session | **2.0%** |
| Q2 | Genre with best 2nd-session retention (≤3 days) | All genres ~100% - everyone came back, so no genre stands out |
| Q3 | OS / app_version combo where users quit unusually fast (broken build) | None found |
| Bonus | Does a heart in session 1 lead to a second session? | Can't tell - 97 of 100 users hearted and almost all came back, so there's nothing to compare |

## 5. Operational Use Case (Python)

`last_watched.py` finds each user's last watched video and POSTs it to a REST
endpoint. It reads the file once (low memory), takes the token from an environment
variable, and has a safe `--dry-run`.

**Notes**

- "Last watched" = the most recent `watch_time` event per user (`watch_time` is the
  only event that proves real viewing; `session_start` just opens the app).
- The endpoint URL, auth, and payload are assumed.

I also created a second solution (last_watched_gold.py) which uses analytics layer as an input instead of the raw events. </br>
I'd go with this solution in production environments because it would save costs and also operational job and the analytics share one definition of "watched". 

Example output:
```
user_1   -> video video_1   @ 2025-04-22T20:31:25
...
Done. users=100 ok=100 failed=0
```

## Three findings I ran into while doing data profiling


1. **`watch_time` is incremental, not cumulative.** Values are small and
   median session total is only 10s. So watch time must be **summed** per session,
   not maxed. Once summed correctly, only **2% of first sessions reach 30s** and that is
   the engagement drop-off the Product team suspected.

2. **`device_os`, `app_version`, `country`, `account_id` are noise.** They change on
   every event inside a session (one session shows iOS + Android + Windows at once),
   so they can't be real per-session values. I read them from the `session_start` row
   only. As a result the Q3 "abnormal drop-off" query finds nothing meaning there is no real
   signal in those fields.

3. **The `session_id` number is not in time order.** e.g. `..._sess_3_2` (18:58) starts
   before `..._sess_3_1` (19:07). So session is ordered by the
   `session_start` timestamp, never by parsing the id. (Retention and heart metrics
   come out near 100% across the board which means we're getting saturated results in this small 5-day sample)


## Real-life PoC architecture

In production the raw files would be a live event stream. The medallion model stays
the same but only the ingestion changes.
This would take me 3-4 working days to have a PoC demo working end-to-end.

![PoC architecture (AWS + Databricks)](poc-architecture.png)

- **API Gateway + Lambda** - one HTTPS endpoint; Lambda validates events and stamps server time.
- **SQS (+ dead-letter queue)** - buffers spikes, retries, quarantines bad messages.
- **Kinesis Firehose -> S3** - batches messages and writes raw JSON to the Bronze bucket.
- **Databricks Auto Loader** - picks up only new S3 files into Delta automatically.
- **Silver / Gold** - the same SQL from this repo, run as Databricks jobs on Delta tables.
- **Serving** - Databricks SQL dashboards on Gold; `last_watched.py` becomes a scheduled reverse-ETL job.
- Reference tables (`users`, `videos`, `devices`) arrive as a nightly batch, not a stream.

Note: This is a micro-batch solution, which fits reporting metrics like retention and drop-off. 
True real-time would be an overkill here.
