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
    m.content,
    CASE WHEN m.is_inbound OR m.sender_type='Staff' THEN NULL
         WHEN m.content LIKE '%feedback is extremely important%' OR m.content LIKE '%Thanks so much for choosing Fitzgerald%' OR m.content LIKE '%leave us a review%' THEN 'Review request (after close)'
         WHEN m.content LIKE '%just checking in to ensure all is well%' THEN 'Post-service check-in'
         WHEN m.content LIKE '%This is your service advisor%' THEN 'Advisor intro'
         WHEN m.send_reason_category='COMPLIANCE' THEN 'Opt-out notice'
         WHEN m.send_reason_category IN ('OPT_IN_GREETING','WELCOME_GREETING') THEN 'Greeting'
         ELSE 'Other automated' END AS auto_type
  FROM `numbox-156523.product.messages` m
  WHERE m.conversation_id IN (SELECT conversation_id FROM convs) AND NOT m._is_deleted
    AND m.channel_type='TWILIO' AND NOT IFNULL(m.is_failed,false) AND m.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
  UNION ALL
  SELECT oc.conversation_id, oc.created_on, 'CALL_OUT', NULL, NULL
  FROM `numbox-156523.product.outbound_calls` oc
  WHERE oc.conversation_id IN (SELECT conversation_id FROM convs) AND NOT oc._is_deleted AND oc.created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)
  UNION ALL
  SELECT p.conversation_id, ic.created_on, 'CALL_IN', NULL, NULL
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
    LAST_VALUE(CASE WHEN kind='TXT_AUTO' THEN auto_type WHEN kind='TXT_STAFF' THEN 'Staff text' WHEN kind='CALL_OUT' THEN 'Staff call' END IGNORE NULLS) OVER prv AS prev_out,
    LAST_VALUE(IF(kind IN ('TXT_STAFF','TXT_AUTO','CALL_OUT'), ts, NULL) IGNORE NULLS) OVER prv AS prev_out_ts,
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
csi AS (
  SELECT conversation_id, TIMESTAMP(bounds_start) ts, predicted_csat
  FROM `numbox-156523.product.customer_sentiment`
  WHERE is_latest_result AND conversation_id IN (SELECT conversation_id FROM convs) AND created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY)),
rattr AS (
  SELECT r.ro_id, r.conversation_id, r.ws, r.we, r.c, pl.name place,
    INITCAP(COALESCE(NULLIF(TRIM(CONCAT(IFNULL(u.first_name,''),' ',IFNULL(u.last_name,''))),''), u.display_name, 'Unassigned')) adv,
    CASE WHEN DATE_TRUNC(r.cd, WEEK(MONDAY)) < DATE_ADD(DATE_TRUNC(DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY), WEEK(MONDAY)), INTERVAL 4 WEEK) THEN 'early'
         WHEN DATE_TRUNC(r.cd, WEEK(MONDAY)) >= DATE_SUB(DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)), INTERVAL 4 WEEK)
          AND DATE_TRUNC(r.cd, WEEK(MONDAY)) < DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)) THEN 'late' ELSE 'mid' END period
  FROM rw r JOIN pl USING (place_id) LEFT JOIN `numbox-156523.product.users` u ON u.user_id = r.employee_user_id),
msgs AS (
  SELECT a.*, f.ts, f.content, f.prev_out, f.prev_out_ts,
    (f.next_staff IS NULL) AS ignored,
    f.ts > a.c AS after_close,
    CASE WHEN EXTRACT(DAYOFWEEK FROM DATETIME(f.ts,'{{TZ}}'))=1 THEN 'Sunday'
         WHEN EXTRACT(DAYOFWEEK FROM DATETIME(f.ts,'{{TZ}}'))=7 AND EXTRACT(HOUR FROM DATETIME(f.ts,'{{TZ}}')) BETWEEN 7 AND 15 THEN 'Business hours'
         WHEN EXTRACT(DAYOFWEEK FROM DATETIME(f.ts,'{{TZ}}')) BETWEEN 2 AND 6 AND EXTRACT(HOUR FROM DATETIME(f.ts,'{{TZ}}')) BETWEEN 7 AND 18 THEN 'Business hours'
         ELSE 'After hours' END AS hours,
    CASE
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'stop|unsubscribe|wrong number|remove me') THEN 'Opt-out / wrong number'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'review|survey|star|rated|5 stars') THEN 'About the review / survey'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'still|again|not fixed|problem|issue|noise|light is|leak|broke|wrong|disappoint|upset|unhappy|terrible|worst|nobody|no one|never called|waiting') THEN 'Problem or complaint'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'cost|price|\$|quote|estimate|charge|bill|invoice|pay|refund|warranty') THEN 'Price, payment or warranty'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'ready|done|status|update|finished|pick ?up|how long|when will|eta|what time|loaner|ride|shuttle') THEN 'Status or pickup'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'appointment|schedule|book|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|drop ?off|come in|bring it') THEN 'Scheduling'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'approve|go ahead|yes please|do it|proceed|ok to|okay to|decline|no thanks|not now|hold off') THEN 'Approve or decline work'
      WHEN REGEXP_CONTAINS(LOWER(f.content), r'thank|appreciate|great service|awesome|excellent|good job|wonderful') THEN 'Thanks / praise'
      ELSE 'Other' END AS topic
  FROM rattr a JOIN flagged f ON f.conversation_id = a.conversation_id AND f.ts >= a.ws AND f.ts < a.we
  WHERE f.in_burst_start AND NOT f.is_ack),
ro_feat AS (
  SELECT a.ro_id, a.place, a.adv, a.period,
    LOGICAL_OR(f.kind='TXT_IN' AND f.in_burst_start AND NOT f.is_ack AND f.next_staff IS NULL) ignored,
    LOGICAL_OR(f.auto_type='Review request (after close)') got_review,
    COUNTIF(f.kind='TXT_STAFF') staff_txt,
    COUNTIF(f.kind='TXT_IN') cust_txt,
    MAX(IF(f.kind='TXT_IN' AND f.in_burst_start AND f.next_staff IS NOT NULL, TIMESTAMP_DIFF(f.next_staff, f.ts, MINUTE), NULL)) worst_reply_min
  FROM rattr a LEFT JOIN flagged f ON f.conversation_id = a.conversation_id AND f.ts >= a.ws AND f.ts < a.we
  GROUP BY 1,2,3,4),
ro_csi AS (
  SELECT r.ro_id, AVG(x.predicted_csat) csi FROM rw r JOIN csi x
    ON x.conversation_id = r.conversation_id AND x.ts >= TIMESTAMP_SUB(r.ws, INTERVAL 12 HOUR) AND x.ts < r.we GROUP BY 1),
rf AS (SELECT f.*, c.csi FROM ro_feat f LEFT JOIN ro_csi c USING (ro_id)),
outp AS (
  SELECT 'ign_prev_out' sec, period, IFNULL(prev_out,'Nothing sent yet') d1, '' d2, COUNT(*) n, COUNTIF(ignored) k, NULL v FROM msgs GROUP BY 1,2,3,4
  UNION ALL SELECT 'ign_timing', period, IF(after_close,'After RO closed','While RO open'), hours, COUNT(*), COUNTIF(ignored), NULL FROM msgs GROUP BY 1,2,3,4
  UNION ALL SELECT 'ign_topic', period, topic, '', COUNT(*), COUNTIF(ignored), NULL FROM msgs GROUP BY 1,2,3,4
  UNION ALL SELECT 'ign_adv', period, place, adv, COUNT(*), COUNTIF(ignored), NULL FROM msgs GROUP BY 1,2,3,4
  UNION ALL SELECT 'ign_total', period, '', '', COUNT(*), COUNTIF(ignored), NULL FROM msgs GROUP BY 1,2,3,4
  UNION ALL SELECT 'ign_topic_prev', period, topic, IFNULL(prev_out,'Nothing sent yet'), COUNT(*), COUNTIF(ignored), NULL FROM msgs WHERE ignored GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_ignored', period, IF(ignored,'Ignored','Not ignored'), IF(cust_txt>0,'customer texted','customer silent'), COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_review', period, IF(got_review,'Got review request','No review request'), '', COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_reply', period, CASE WHEN worst_reply_min IS NULL THEN 'No customer text answered' WHEN worst_reply_min < 15 THEN 'a <15 min' WHEN worst_reply_min < 60 THEN 'b 15-60 min' WHEN worst_reply_min < 240 THEN 'c 1-4 h' ELSE 'd 4 h+' END, '', COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_staff', period, CASE WHEN staff_txt=0 THEN '0' WHEN staff_txt=1 THEN '1' WHEN staff_txt<=3 THEN '2-3' ELSE '4+' END, '', COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_adv', period, place, adv, COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4
  UNION ALL SELECT 'csi_place', period, place, '', COUNTIF(csi IS NOT NULL), COUNT(*), ROUND(AVG(csi),1) FROM rf GROUP BY 1,2,3,4)
SELECT CONCAT(sec,'|',period,'|',d1,'|',d2) AS key, sec, period, d1, d2, n, k, v,
  ROUND(SAFE_DIVIDE(k, n)*100, 1) AS rate
FROM outp
WHERE period != 'mid' AND sec != 'ign_topic_prev'
ORDER BY sec, d1, d2, period
