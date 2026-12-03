-- AA Availability Gap engine
-- One row per Appointment Agent account (place) x service, plus an "ALL SERVICES" row per account.
-- Scheduler side  : agents.agents_timeslots   (what the connected scheduler/DMS returned as the earliest open slot)
-- Customer side   : agents.booking_demand_by_slot (the time the customer asked to book — first book_appointment call per session)
-- Placeholders    : {{DAYS}} lookback window (e.g. 30), {{PLACE_FILTER}} e.g. TRUE  or  place_id IN ('id1','id2')
WITH params AS (SELECT TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL {{DAYS}} DAY) AS t0),
pl AS (
  SELECT p.place_id, p.name AS account, COALESCE(p.reporting_timezone, p.time_zone, "America/New_York") AS tz, pg.name AS dealer_group
  FROM `numbox-156523.product.places` p
  LEFT JOIN `numbox-156523.numbox_public.place` np ON np.id = p.place_id
  LEFT JOIN `numbox-156523.numbox_public.place_group` pg ON pg.id = np.place_group_id),
integ AS (
  SELECT s.place_id, ANY_VALUE(av.name) AS scheduler
  FROM `numbox-156523.numbox_public.appointment_agent_settings` s
  JOIN `numbox-156523.numbox_public.active_integration` ai ON ai.id = s.active_integration_id
  JOIN `numbox-156523.numbox_public.available_integration` av ON av.id = ai.integration_id
  WHERE NOT IFNULL(s._fivetran_deleted, FALSE)
  GROUP BY 1),
-- every timeslot lookup, exploded to one row per requested service
lk AS (
  SELECT t.session_id, t.place_id, t.created_at, t.is_success, t.timeslot_count, t.first_slot_at,
         LOWER(TRIM(JSON_VALUE(sv))) AS service
  FROM `numbox-156523.agents.agents_timeslots` t, params, UNNEST(JSON_QUERY_ARRAY(t.services)) sv
  WHERE t.created_at >= params.t0 AND t.place_id IS NOT NULL AND {{PLACE_FILTER}}),
-- session x service: when the customer started looking, and the earliest slot the scheduler ever offered
ss AS (
  SELECT session_id, place_id, service,
         MIN(created_at) AS session_start,
         MIN(first_slot_at) AS first_slot_at,
         LOGICAL_OR(is_success) AS any_success
  FROM lk GROUP BY 1,2,3),
-- customer's requested time: the FIRST book_appointment call of the session (before any negotiation retries)
req AS (
  SELECT session_id,
         ARRAY_AGG(STRUCT(TIMESTAMP(appointment_time_raw) AS req_ts, appointment_time_local AS req_local,
                          appointment_hour AS req_hour, was_timeslot_accepted AS accepted, created_at)
                   ORDER BY created_at LIMIT 1)[OFFSET(0)] AS r,
         LOGICAL_OR(session_completed_booking) AS booked,
         COUNT(*) AS attempts
  FROM `numbox-156523.agents.booking_demand_by_slot`, params
  WHERE created_at >= params.t0 AND SAFE.TIMESTAMP(appointment_time_raw) IS NOT NULL
  GROUP BY 1),
sess AS (
  SELECT ss.*, req.r.req_ts, req.r.req_local, req.r.req_hour, req.r.accepted, req.booked, req.attempts,
         TIMESTAMP_DIFF(ss.first_slot_at, ss.session_start, MINUTE) / 1440 AS avail_days,
         TIMESTAMP_DIFF(req.r.req_ts, ss.session_start, MINUTE) / 1440 AS req_days
  FROM ss LEFT JOIN req USING (session_id)),
-- latest scheduler answer per place x service = "next available appointment" right now
latest AS (
  SELECT place_id, service,
         ARRAY_AGG(STRUCT(first_slot_at, created_at) ORDER BY created_at DESC LIMIT 1)[OFFSET(0)] AS l
  FROM lk WHERE is_success AND first_slot_at IS NOT NULL
  GROUP BY 1,2),
latest_all AS (
  SELECT place_id, ARRAY_AGG(STRUCT(first_slot_at, created_at) ORDER BY created_at DESC LIMIT 1)[OFFSET(0)] AS l
  FROM lk WHERE is_success AND first_slot_at IS NOT NULL GROUP BY 1),
agg AS (
  SELECT place_id, IF(GROUPING(service) = 1, 'ALL SERVICES', service) AS svc, GROUPING(service) AS is_total,
    COUNT(*) AS sessions,
    COUNTIF(any_success AND first_slot_at IS NULL) AS sessions_no_slots,
    AVG(avail_days) AS avail_avg_days,
    APPROX_QUANTILES(avail_days, 100)[OFFSET(50)] AS avail_med_days,
    COUNTIF(req_ts IS NOT NULL) AS requests,
    AVG(req_days) AS req_avg_days,
    APPROX_QUANTILES(req_days, 100)[OFFSET(50)] AS req_med_days,
    AVG(req_hour + EXTRACT(MINUTE FROM req_local) / 60) AS req_avg_hour,
    APPROX_TOP_COUNT(req_hour, 1)[SAFE_OFFSET(0)].value AS req_top_hour,
    COUNTIF(req_ts IS NOT NULL AND first_slot_at IS NOT NULL AND req_ts < first_slot_at) AS req_before_first_slot,
    COUNTIF(req_ts IS NOT NULL AND NOT accepted) AS first_ask_rejected,
    COUNTIF(booked) AS booked
  FROM sess
  GROUP BY GROUPING SETS ((place_id, service), (place_id)))
SELECT
  IFNULL(pl.dealer_group, '') AS dealer_group,
  pl.account, a.place_id, IFNULL(i.scheduler, 'Unknown') AS scheduler, a.svc AS service, a.is_total = 1 AS is_total,
  a.sessions,
  -- scheduler (integration) side
  FORMAT_DATETIME('%a %b %d %I:%M %p', DATETIME(COALESCE(lt.l.first_slot_at, la.l.first_slot_at), pl.tz)) AS next_available_slot,
  FORMAT_TIMESTAMP('%b %d %H:%M UTC', COALESCE(lt.l.created_at, la.l.created_at)) AS next_slot_checked_at,
  ROUND(TIMESTAMP_DIFF(COALESCE(lt.l.first_slot_at, la.l.first_slot_at), CURRENT_TIMESTAMP(), MINUTE) / 1440, 1) AS next_slot_days_from_now,
  CASE WHEN COALESCE(lt.l.first_slot_at, la.l.first_slot_at) IS NULL THEN 'none returned'
       WHEN COALESCE(lt.l.first_slot_at, la.l.first_slot_at) < CURRENT_TIMESTAMP() THEN 'stale (slot passed)'
       ELSE 'open' END AS next_slot_status,
  ROUND(a.avail_avg_days, 1) AS sched_avg_days_out,
  ROUND(a.avail_med_days, 1) AS sched_median_days_out,
  ROUND(SAFE_DIVIDE(a.sessions_no_slots, a.sessions) * 100, 1) AS pct_no_slots_returned,
  -- customer side
  a.requests,
  ROUND(a.req_avg_days, 1) AS cust_avg_days_out,
  ROUND(a.req_med_days, 1) AS cust_median_days_out,
  FORMAT_TIME('%I:%M %p', TIME_ADD(TIME '00:00:00', INTERVAL CAST(a.req_avg_hour * 60 AS INT64) MINUTE)) AS cust_avg_time_of_day,
  FORMAT_TIME('%I %p', TIME(a.req_top_hour, 0, 0)) AS cust_most_requested_hour,
  -- the gap
  ROUND(a.avail_avg_days - a.req_avg_days, 1) AS gap_avg_days,
  ROUND(a.avail_med_days - a.req_med_days, 1) AS gap_median_days,
  ROUND(SAFE_DIVIDE(a.req_before_first_slot, a.requests) * 100, 1) AS pct_asked_before_first_slot,
  ROUND(SAFE_DIVIDE(a.first_ask_rejected, a.requests) * 100, 1) AS pct_first_ask_rejected,
  ROUND(SAFE_DIVIDE(a.booked, a.sessions) * 100, 1) AS booking_rate_pct
FROM agg a
JOIN pl USING (place_id)
LEFT JOIN integ i USING (place_id)
LEFT JOIN latest lt ON lt.place_id = a.place_id AND lt.service = a.svc
LEFT JOIN latest_all la ON la.place_id = a.place_id AND a.is_total = 1
WHERE a.sessions >= 5
ORDER BY pl.account, a.is_total DESC, a.sessions DESC
