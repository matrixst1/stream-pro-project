-- Analytics queries


-- Q1. % of NEW users who reach >= 30s watch_time in their FIRST session.
--  New user = the user's session_seq = 1
SELECT
    ROUND(100.0 * COUNT(*) FILTER (WHERE watched_30s_plus) / COUNT(*), 1)
        AS pct_new_users_reaching_30s
FROM fct_first_sessions;


-- Q2. Which video GENRES drive the highest 2nd-session retention within 3 days?
WITH first_session_genres AS (
    SELECT DISTINCT fs.user_id, fs.session_start_ts, v.genre
    FROM fct_first_sessions fs
    JOIN fct_events  e ON e.session_id = fs.session_id
    JOIN dim_videos  v ON v.video_id   = e.video_id
),
second_session AS (
    SELECT user_id, session_start_ts AS second_ts
    FROM fct_sessions
    WHERE session_seq = 2
)
SELECT
    g.genre,
    COUNT(DISTINCT g.user_id) AS users_started_here,
    COUNT(DISTINCT CASE
        WHEN datediff('day', g.session_start_ts, s.second_ts) BETWEEN 0 AND 3
        THEN g.user_id END) AS retained_3d,
    ROUND(100.0 * COUNT(DISTINCT CASE
        WHEN datediff('day', g.session_start_ts, s.second_ts) BETWEEN 0 AND 3
        THEN g.user_id END) / COUNT(DISTINCT g.user_id), 1) AS retention_pct
FROM first_session_genres g
LEFT JOIN second_session  s ON s.user_id = g.user_id
GROUP BY g.genre
ORDER BY retention_pct DESC;


-- Q3. device_os / app_version combos with abnormally HIGH drop-off
--     Drop-off = first session that never passed 10s of watch time.

WITH base AS (
    SELECT device_os, app_version,
           COUNT(*)                                  AS sessions,
           AVG(CASE WHEN NOT watched_10s_plus THEN 1.0 ELSE 0 END) AS dropoff_rate
    FROM fct_first_sessions
    GROUP BY device_os, app_version
),
platform AS (
    SELECT AVG(CASE WHEN NOT watched_10s_plus THEN 1.0 ELSE 0 END) AS avg_dropoff
    FROM fct_first_sessions
)
SELECT
    b.device_os, b.app_version, b.sessions,
    ROUND(b.dropoff_rate*100, 1)  AS dropoff_pct,
    ROUND((SELECT avg_dropoff FROM platform)*100, 1) AS platform_avg_pct
FROM base b
WHERE b.sessions >= 20
  AND b.dropoff_rate > (SELECT avg_dropoff FROM platform) * 1.25
ORDER BY b.dropoff_rate DESC;


-- BONUS. Does a "heart" in session 1 boost the chance of a 2nd session?
WITH s1 AS (
    SELECT user_id, had_heart FROM fct_first_sessions
),
has_s2 AS (
    SELECT DISTINCT user_id FROM fct_sessions WHERE session_seq = 2
)
SELECT
    s1.had_heart,
    COUNT(*)                                                   AS users,
    COUNT(h.user_id)                                           AS came_back,
    ROUND(100.0 * COUNT(h.user_id) / COUNT(*), 1)             AS second_session_rate
FROM s1
LEFT JOIN has_s2 h ON h.user_id = s1.user_id
GROUP BY s1.had_heart;
