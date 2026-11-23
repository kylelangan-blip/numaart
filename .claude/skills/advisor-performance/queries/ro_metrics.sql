WITH params AS (SELECT DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY) AS d0, CURRENT_DATE('{{TZ}}') AS d1),
pl AS (SELECT place_id, name FROM `numbox-156523.product.places` WHERE place_id IN ({{PLACE_IDS}})),
ro0 AS (
  SELECT r.ro_id, r.place_id, r.order_number, r.conversation_id, r.employee_user_id,
         TIMESTAMP(r.opened_time) o, TIMESTAMP(r.completed_time) c, DATE(r.completed_time_place) cd
  FROM `numbox-156523.product.repair_orders` r, params
  WHERE r.place_id IN (SELECT place_id FROM pl) AND r.status='COMPLETE'
    AND DATE(r.completed_time_place) BETWEEN params.d0 AND params.d1
  QUALIFY ROW_NUMBER() OVER (PARTITION BY r.place_id, r.order_number ORDER BY r.completed_time DESC)=1),
rw AS (
  SELECT *, o AS ws,
    LEAST(TIMESTAMP_ADD(c, INTERVAL 24 HOUR),
          GREATEST(IFNULL(LEAD(o) OVER (PARTITION BY conversation_id ORDER BY o), TIMESTAMP '2100-01-01'), c)) AS we
  FROM ro0),
convs AS (SELECT DISTINCT conversation_id, place_id FROM rw),
part AS (
  SELECT DISTINCT m.conversation_id, m.place_id, m.customer_participant_id pid
  FROM `numbox-156523.product.messages` m
  WHERE m.conversation_id IN (SELECT conversation_id FROM convs) AND m.customer_participant_id IS NOT NULL
    AND m.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 200 DAY)),
ev AS (
  SELECT m.conversation_id, m.created_on ts,
    CASE WHEN m.is_inbound THEN 'TXT_IN' WHEN m.sender_type='Staff' THEN 'TXT_STAFF' ELSE 'TXT_AUTO' END kind,
    m.content
  FROM `numbox-156523.product.messages` m
  WHERE m.conversation_id IN (SELECT conversation_id FROM convs) AND NOT m._is_deleted
    AND m.channel_type='TWILIO' AND NOT IFNULL(m.is_failed,false) AND m.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
  UNION ALL
  SELECT oc.conversation_id, oc.created_on, 'CALL_OUT', NULL
  FROM `numbox-156523.product.outbound_calls` oc
  WHERE oc.conversation_id IN (SELECT conversation_id FROM convs) AND NOT oc._is_deleted AND oc.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
  UNION ALL
  SELECT p.conversation_id, ic.created_on, 'CALL_IN', NULL
  FROM `numbox-156523.product.inbound_calls` ic
  JOIN part p ON p.pid = ic.participant_id AND p.place_id = ic.place_id
  WHERE ic.place_id IN (SELECT place_id FROM pl) AND NOT ic._is_deleted AND ic.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
    AND IFNULL(ic.call_outcome,'') != 'ROUTING_VALIDATION'),
seq AS (
  SELECT *,
    MIN(IF(kind IN ('TXT_STAFF','CALL_OUT'), ts, NULL)) OVER nxt AS next_staff,
    MIN(IF(kind = 'TXT_IN', ts, NULL)) OVER nxt AS next_in,
    LAST_VALUE(IF(kind != 'TXT_AUTO', kind, NULL) IGNORE NULLS) OVER prv AS prev_human,
    LAG(kind) OVER (PARTITION BY conversation_id ORDER BY ts) AS prev_any,
    REGEXP_CONTAINS(LOWER(TRIM(IFNULL(content,''))),
      r'^((ok|okay|k|kk|thanks?|thank you|thank you so much|thanks so much|thx|ty|great|perfect|cool|awesome|sounds good|got it|will do|yes|yep|yeah|sure|appreciate it|ok thanks?|okay thanks?|ok thank you|okay thank you|great thanks?|great thank you|perfect thanks?|perfect thank you|see you soon|on my way|omw)[\s!.,]*\W*|(liked|loved|emphasized|laughed at|reacted) .*)$') AS is_ack
  FROM ev
  WINDOW nxt AS (PARTITION BY conversation_id ORDER BY ts ROWS BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING),
         prv AS (PARTITION BY conversation_id ORDER BY ts ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)),
flagged AS (
  SELECT *,
    (kind='TXT_IN' AND IFNULL(prev_human,'') != 'TXT_IN') AS in_burst_start,
    (kind IN ('TXT_STAFF','TXT_AUTO') AND IFNULL(prev_any,'') NOT IN ('TXT_STAFF','TXT_AUTO','CALL_OUT')) AS out_burst_start
  FROM seq),
scores AS (
  SELECT t.conversation_id, t.created_on ts, AVG(ts.rating) score
  FROM `numbox-156523.product.transcript_score` ts
  JOIN `numbox-156523.numbox_public.transcript` t ON t.id = ts.transcript_id
  WHERE t.conversation_id IN (SELECT conversation_id FROM convs) AND t.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
  GROUP BY 1,2),
csi AS (
  SELECT conversation_id, TIMESTAMP(bounds_start) ts, predicted_csat
  FROM `numbox-156523.product.customer_sentiment`
  WHERE is_latest_result AND conversation_id IN (SELECT conversation_id FROM convs) AND created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)),
per_ro AS (
  SELECT r.ro_id, r.place_id, r.employee_user_id, r.cd, r.order_number,
    COUNTIF(f.kind='TXT_IN') t_in, COUNTIF(f.kind='TXT_STAFF') t_staff, COUNTIF(f.kind='TXT_AUTO') t_auto,
    COUNTIF(f.kind='CALL_IN') c_in, COUNTIF(f.kind='CALL_OUT') c_out,
    ARRAY_AGG(IF(f.in_burst_start AND f.next_staff IS NOT NULL, TIMESTAMP_DIFF(f.next_staff, f.ts, SECOND)/60, NULL) IGNORE NULLS) staff_rt,
    ARRAY_AGG(IF(f.out_burst_start AND f.next_in IS NOT NULL AND f.next_in < TIMESTAMP_ADD(f.ts, INTERVAL 7 DAY), TIMESTAMP_DIFF(f.next_in, f.ts, SECOND)/60, NULL) IGNORE NULLS) cust_rt,
    COUNTIF(f.in_burst_start AND NOT f.is_ack AND f.next_staff IS NULL) ignored_msgs,
    COUNTIF(f.kind='TXT_IN' AND NOT IFNULL(f.is_ack,false)) cust_substantive
  FROM rw r LEFT JOIN flagged f ON f.conversation_id = r.conversation_id AND f.ts >= r.ws AND f.ts < r.we
  GROUP BY 1,2,3,4,5),
sc_ro AS (
  SELECT r.ro_id, ARRAY_AGG(s.score) call_scores FROM rw r JOIN scores s
    ON s.conversation_id = r.conversation_id AND s.ts >= r.ws AND s.ts < TIMESTAMP_ADD(r.we, INTERVAL 2 HOUR) GROUP BY 1),
csi_ro AS (
  SELECT r.ro_id, ARRAY_AGG(x.predicted_csat) csi_scores FROM rw r JOIN csi x
    ON x.conversation_id = r.conversation_id AND x.ts >= TIMESTAMP_SUB(r.ws, INTERVAL 12 HOUR) AND x.ts < r.we GROUP BY 1),
per_ro2 AS (
  SELECT p.*, IFNULL(sc.call_scores, []) call_scores, IFNULL(ci.csi_scores, []) csi_scores
  FROM per_ro p LEFT JOIN sc_ro sc USING (ro_id) LEFT JOIN csi_ro ci USING (ro_id))
,
per_ro3 AS (
  SELECT p.*, DATE_TRUNC(cd, WEEK(MONDAY)) wk,
    INITCAP(COALESCE(NULLIF(TRIM(CONCAT(IFNULL(u.first_name,''),' ',IFNULL(u.last_name,''))),''), u.display_name, 'Unassigned')) adv,
    pl.name place,
    (SELECT AVG(x) FROM UNNEST(call_scores) x) ro_cs,
    (SELECT AVG(x) FROM UNNEST(csi_scores) x) ro_csi
  FROM per_ro2 p LEFT JOIN `numbox-156523.product.users` u ON u.user_id = p.employee_user_id
  JOIN pl USING (place_id)),
agg AS (
  SELECT
    CASE WHEN GROUPING(wk)=0 AND GROUPING(place)=0 AND GROUPING(adv)=0 THEN 'wpa'
         WHEN GROUPING(wk)=1 AND GROUPING(place)=0 AND GROUPING(adv)=0 THEN 'pa'
         WHEN GROUPING(wk)=0 AND GROUPING(place)=0 THEN 'wp'
         WHEN GROUPING(wk)=1 AND GROUPING(place)=0 THEN 'p'
         WHEN GROUPING(wk)=0 THEN 'w' ELSE 'all' END grp,
    wk, place, adv,
    COUNT(*) ros, SUM(t_in) t_in, SUM(t_staff) t_staff, SUM(t_auto) t_auto, SUM(c_in) c_in, SUM(c_out) c_out,
    ARRAY_CONCAT_AGG(staff_rt) srt, ARRAY_CONCAT_AGG(cust_rt) crt,
    SUM(ignored_msgs) ign_msgs, COUNTIF(ignored_msgs>0) ign_ros, COUNTIF(cust_substantive>0) ros_w_in,
    COUNTIF(ro_cs IS NOT NULL) ros_cs, AVG(ro_cs) cs_avg, COUNTIF(ro_csi IS NOT NULL) ros_csi, AVG(ro_csi) csi_avg
  FROM per_ro3
  GROUP BY GROUPING SETS ((wk, place, adv), (place, adv), (wk, place), (place), (wk), ()))
SELECT grp,
  CONCAT(grp,'|',IFNULL(CAST(wk AS STRING),''),'|',IFNULL(place,''),'|',IFNULL(adv,'')) AS key,
  CAST(wk AS STRING) AS wk,
  wk IS NOT NULL AND wk < DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)) AS full_week,
  place, adv, ros,
  t_in, t_staff, t_auto, c_in, c_out,
  ROUND(t_in/ros, 2) AS t_in_pr,
  ROUND((t_staff+t_auto)/ros, 2) AS t_out_pr,
  ROUND(t_staff/ros, 2) AS t_staff_pr,
  ROUND(t_auto/ros, 2) AS t_auto_pr,
  ROUND(c_in/ros, 2) AS c_in_pr,
  ROUND(c_out/ros, 2) AS c_out_pr,
  ARRAY_LENGTH(srt) AS srt_n,
  ROUND((SELECT AVG(x) FROM UNNEST(srt) x), 1) AS srt_avg_min,
  ROUND((SELECT AVG(x) FROM UNNEST(srt) x)/60, 1) AS srt_avg_hr,
  ROUND((SELECT APPROX_QUANTILES(x, 2)[OFFSET(1)] FROM UNNEST(srt) x), 1) AS srt_med_min,
  ARRAY_LENGTH(crt) AS crt_n,
  ROUND((SELECT AVG(x) FROM UNNEST(crt) x), 1) AS crt_avg_min,
  ROUND((SELECT AVG(x) FROM UNNEST(crt) x)/60, 1) AS crt_avg_hr,
  ROUND((SELECT APPROX_QUANTILES(x, 2)[OFFSET(1)] FROM UNNEST(crt) x), 1) AS crt_med_min,
  ign_msgs, ign_ros, ros_w_in,
  ROUND(SAFE_DIVIDE(ign_ros, ros_w_in)*100, 1) AS ign_pct,
  ros_cs, ROUND(cs_avg, 2) AS cs_avg,
  ros_csi, ROUND(csi_avg, 1) AS csi_avg,
  (SELECT CAST(d0 AS STRING) FROM params) AS d0,
  (SELECT CAST(d1 AS STRING) FROM params) AS d1
FROM agg
ORDER BY grp, wk, place, adv
