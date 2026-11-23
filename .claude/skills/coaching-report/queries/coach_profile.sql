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
    (kind='TXT_IN' AND REGEXP_CONTAINS(LOWER(IFNULL(content,'')), r'thank|appreciate|great service|excellent|awesome job|great job|good job')) AS is_thanks,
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
cls AS (
  SELECT a.ro_id, a.place, a.adv, a.period, f.ts, f.next_staff, f.prev_out,
    LOWER(IFNULL(f.content,'')) t, LENGTH(TRIM(IFNULL(f.content,''))) len, STRPOS(IFNULL(f.content,''), '?') > 0 q
  FROM rattr a JOIN flagged f ON f.conversation_id = a.conversation_id AND f.ts >= a.ws AND f.ts < a.we
  WHERE f.in_burst_start AND NOT f.is_ack),
cat AS (
  SELECT *,
    CASE
      WHEN REGEXP_CONTAINS(t, r'^(liked|loved|emphasized|laughed at|reacted|disliked|questioned) |^\s*\S{1,3}\s+to “|좋아요|j’aime|ajouté|me gusta') THEN 'Reaction or short reply'
      WHEN REGEXP_CONTAINS(t, r'\bstop\b|unsubscribe|wrong number|remove me') THEN 'Opt-out or wrong number'
      WHEN REGEXP_CONTAINS(t, r'still|again|not fixed|problem|issue|noise|leak|broke|wrong|disappoint|upset|unhappy|terrible|worst|nobody|no one|never called|scratch|damage|dent|psi|warning light|check engine|not working|doesn.t work') THEN 'Problem or complaint'
      WHEN REGEXP_CONTAINS(t, r'cost|price|\$|quote|estimate|charge|bill|invoice|pay|refund|warranty|approve|go ahead|yes,? please|please do|proceed|install|can we do|add (that|it|the)|decline|hold off|not now') THEN 'Approval, price or payment'
      WHEN REGEXP_CONTAINS(t, r'appointment|schedule|reschedul|book|drop ?off|come in|bring it|available (on|tomorrow)|next week') THEN 'Scheduling'
      WHEN REGEXP_CONTAINS(t, r'lyft|uber|shuttle|pick me up|send (a|the) (car|ride)|\d{3,6} [a-z0-9 .]+ (rd|road|ave|avenue|blvd|st|street|dr|drive|court|ct|terrace|way|pike|lane|ln|pl|place|cir)\b') THEN 'Ride request'
      WHEN REGEXP_CONTAINS(t, r'call me|give me a call|call back|call (him|her) back|talk on the phone|available to talk|text my|text directly|reach me') THEN 'Call-back or contact request'
      WHEN REGEXP_CONTAINS(t, r'how long|how much longer|progress|timeframe|time frame|how close|checked in|status|update|ready|done yet|finished|when (will|can|should)|eta') THEN 'Status question'
      WHEN q THEN 'Other question'
      WHEN REGEXP_CONTAINS(t, r'on my way|on may way|omw|be there|heading|headed|leaving|arriving|be over|be by|i.ll come|coming|will come|pick (it|the car|the vehicle|up)|see you') THEN 'On my way / pickup ETA'
      WHEN REGEXP_CONTAINS(t, r'thank|thx|appreciate|great|perfect|awesome|amazing|fantastic|excellent|wonderful|terrific|beauty|fab|super|incredible') THEN 'Thanks or praise'
      WHEN len <= 15 THEN 'Reaction or short reply'
      ELSE 'Other information' END AS category
  FROM cls),
tiered AS (
  SELECT *,
    CASE WHEN category IN ('Problem or complaint','Approval, price or payment','Scheduling','Ride request','Call-back or contact request','Status question','Other question') THEN 'action'
         WHEN category = 'Other information' THEN 'info' ELSE 'low' END AS tier,
    next_staff IS NULL AS ignored,
    prev_out IN ('Opt-out notice','Greeting','Advisor intro') AS first_contact,
    IF(next_staff IS NOT NULL, TIMESTAMP_DIFF(next_staff, ts, SECOND)/60, NULL) AS reply_min
  FROM cat),
rocsi AS (
  SELECT r.ro_id, AVG(x.predicted_csat) csi FROM rw r JOIN csi x
    ON x.conversation_id = r.conversation_id AND x.ts >= TIMESTAMP_SUB(r.ws, INTERVAL 12 HOUR) AND x.ts < r.we GROUP BY 1),
rofeat AS (
  SELECT a.ro_id, ANY_VALUE(a.place) place, ANY_VALUE(a.adv) adv, ANY_VALUE(a.period) period, ANY_VALUE(c.csi) csi,
    LOGICAL_OR(IFNULL(f.is_thanks, false)) thanked
  FROM rattr a LEFT JOIN rocsi c USING (ro_id)
  LEFT JOIN flagged f ON f.conversation_id = a.conversation_id AND f.ts >= a.ws AND f.ts < a.we
  GROUP BY a.ro_id),
ro_g AS (
  SELECT IFNULL(place,'All') place, IFNULL(adv,'All') adv, COUNT(*) ros, COUNTIF(csi IS NOT NULL) csi_n, AVG(csi) csi,
    AVG(IF(period='early', csi, NULL)) csi_early, AVG(IF(period='late', csi, NULL)) csi_late, COUNTIF(thanked) thanked_ros
  FROM rofeat GROUP BY GROUPING SETS ((place, adv), (place), ())),
msg_g AS (
  SELECT IFNULL(place,'All') place, IFNULL(adv,'All') adv, COUNT(*) txt, COUNTIF(ignored) ign,
    COUNTIF(tier='action') act, COUNTIF(tier='action' AND ignored) act_ign,
    COUNTIF(tier='low' AND ignored) low_ign, COUNTIF(tier='info' AND ignored) info_ign,
    COUNTIF(first_contact) fc, COUNTIF(first_contact AND ignored) fc_ign,
    COUNTIF(tier='action' AND ignored AND period='early') act_ign_early, COUNTIF(tier='action' AND period='early') act_early,
    COUNTIF(tier='action' AND ignored AND period='late') act_ign_late, COUNTIF(tier='action' AND period='late') act_late,
    APPROX_QUANTILES(IF(tier='action', reply_min, NULL), 2)[OFFSET(1)] act_reply_med,
    SAFE_DIVIDE(COUNTIF(tier='action' AND reply_min <= 15), COUNTIF(tier='action' AND reply_min IS NOT NULL)) act_15
  FROM tiered GROUP BY GROUPING SETS ((place, adv), (place), ())),
cat_g AS (
  SELECT IFNULL(adv,'All') adv, category, tier, COUNT(*) n, COUNTIF(ignored) ign
  FROM tiered GROUP BY GROUPING SETS ((adv, category, tier), (category, tier)))
SELECT STRING_AGG(line, '\n' ORDER BY line) FROM (
  SELECT ARRAY_TO_STRING(['A', r.place, r.adv, CAST(r.ros AS STRING), CAST(r.csi_n AS STRING), FORMAT('%.1f', r.csi), IFNULL(FORMAT('%.1f', r.csi_early),''), IFNULL(FORMAT('%.1f', r.csi_late),''), CAST(r.thanked_ros AS STRING),
     CAST(m.txt AS STRING), CAST(m.ign AS STRING), CAST(m.act AS STRING), CAST(m.act_ign AS STRING), CAST(m.low_ign AS STRING), CAST(m.info_ign AS STRING), CAST(m.fc AS STRING), CAST(m.fc_ign AS STRING),
     CAST(m.act_ign_early AS STRING), CAST(m.act_early AS STRING), CAST(m.act_ign_late AS STRING), CAST(m.act_late AS STRING), IFNULL(FORMAT('%.1f', m.act_reply_med),''), IFNULL(FORMAT('%.2f', m.act_15),'')], '|') line
  FROM ro_g r JOIN msg_g m USING (place, adv)
  UNION ALL
  SELECT ARRAY_TO_STRING(['C', adv, tier, category, CAST(n AS STRING), CAST(ign AS STRING)], '|') FROM cat_g)

