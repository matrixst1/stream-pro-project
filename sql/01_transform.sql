
-- Transformation layer 
-- Dialect: DuckDB 

-- BRONZE layer
CREATE OR REPLACE TABLE bronze_events AS
  SELECT * FROM read_json_auto('events.jsonl');

CREATE OR REPLACE TABLE bronze_users AS
  SELECT * FROM read_csv_auto('users.csv', header=true, types={'signup_date':'VARCHAR'});

CREATE OR REPLACE TABLE bronze_videos AS
  SELECT * FROM read_csv_auto('videos.csv', header=true);

CREATE OR REPLACE TABLE bronze_devices AS
  SELECT * FROM read_csv_auto('devices.csv', header=true);

-- SILVER layer

-- Users: dates arrive as dd/mm/yyyy so they are casted to DATE
CREATE OR REPLACE TABLE dim_users AS
SELECT
    user_id,
    strptime(signup_date, '%d/%m/%Y')::DATE AS signup_date,
    subscription_tier,
    age_group,
    gender
    -- email is intentionally excluded. It's PII data and it's not needed for product analytics
FROM bronze_users
WHERE user_id IS NOT NULL;


CREATE OR REPLACE TABLE dim_videos AS
SELECT
    video_id,
    title,
    genre,
    duration_seconds,
    patent_id
FROM bronze_videos
WHERE video_id LIKE 'video_%'        
-- The filter above is used to filter out noise data i.e. there was a record genre='genre'
  AND duration_seconds IS NOT NULL;

-- Devices: this file has no key into the event stream 
-- It will be used as a reference catalog of valid device, os, model, os_version combos
CREATE OR REPLACE TABLE dim_device_catalogue AS
SELECT DISTINCT device, os, model, os_version
FROM bronze_devices;

-- Events with grain at one row per event
CREATE OR REPLACE TABLE fct_events AS
SELECT
    timestamp::TIMESTAMP AS event_ts,
    user_id,
    session_id,
    event_name,
    video_id,
    value AS event_value,  
    device, device_os, app_version, network_type, country
FROM bronze_events
WHERE user_id IS NOT NULL AND session_id IS NOT NULL;


-- GOLD layer
-- fct_sessions table with grain at one row per session_id)
CREATE OR REPLACE TABLE fct_sessions AS
WITH starts AS (   -- one anchor row per session = the session_start event
    SELECT session_id, user_id, event_ts AS session_start_ts,
           device_os, app_version, device, country
    FROM fct_events
    WHERE event_name = 'session_start'
),
ends AS (
    SELECT session_id, MAX(event_ts) AS session_end_ts
    FROM fct_events
    WHERE event_name = 'session_end'
    GROUP BY session_id
),
agg AS (
    SELECT
        session_id,
        SUM(CASE WHEN event_name='watch_time' THEN event_value ELSE 0 END) AS total_watch_seconds,
        COUNT(*) FILTER (WHERE event_name='heart')       AS n_hearts,
        COUNT(*) FILTER (WHERE event_name='like')        AS n_likes,
        COUNT(*) FILTER (WHERE event_name='watch_time')  AS n_watch_events,
        COUNT(DISTINCT video_id)                         AS n_videos_touched
    FROM fct_events
    GROUP BY session_id
)
SELECT
    s.session_id,
    s.user_id,
    s.session_start_ts,
    e.session_end_ts,
    datediff('second', s.session_start_ts, e.session_end_ts) AS session_duration_seconds,
    COALESCE(a.total_watch_seconds, 0)                       AS total_watch_seconds,
    a.n_hearts, a.n_likes, a.n_watch_events, a.n_videos_touched,
    -- engagement flags
    (COALESCE(a.total_watch_seconds,0) >= 10) AS watched_10s_plus,
    (COALESCE(a.total_watch_seconds,0) >= 30) AS watched_30s_plus,
    (a.n_hearts > 0)                          AS had_heart,
    -- session ordering per user
    ROW_NUMBER() OVER (PARTITION BY s.user_id ORDER BY s.session_start_ts) AS session_seq,
    s.device_os, s.app_version, s.device, s.country
FROM starts s
LEFT JOIN ends e USING (session_id)
LEFT JOIN agg  a USING (session_id);

-- flag table: first session per user. This is only used by retention queries.
CREATE OR REPLACE TABLE fct_first_sessions AS
SELECT * FROM fct_sessions WHERE session_seq = 1;
