WITH params AS (SELECT DATE '2026-05-01' d0, CURRENT_DATE('America/New_York') d1),
dyer_acct AS (SELECT 'ccb98896-428e-11f1-b0b8-732f0b342215' a),
sp AS (SELECT place_id, name, account_id FROM `numbox-156523.product.places` WHERE inbox_type='AUTO_SERVICE' AND status='ACTIVE'),
calls AS (SELECT place_id, COUNT(*)/7 calls_pm, COUNT(DISTINCT FORMAT_DATE('%Y-%m', DATE(created_on_place))) months
  FROM `numbox-156523.product.inbound_calls`
  WHERE place_id IN (SELECT place_id FROM sp) AND NOT _is_deleted AND IFNULL(call_outcome,'')!='ROUTING_VALIDATION'
    AND DATE(created_on_place) BETWEEN '2026-05-01' AND '2026-11-30' GROUP BY 1),
ro90 AS (SELECT place_id, employee_user_id, COUNT(DISTINCT order_number) n FROM `numbox-156523.product.repair_orders`
  WHERE place_id IN (SELECT place_id FROM sp) AND status='COMPLETE' AND DATE(completed_time_place) >= DATE_SUB(CURRENT_DATE(), INTERVAL 90 DAY)
    AND employee_user_id IS NOT NULL GROUP BY 1,2),
adv AS (SELECT place_id, COUNTIF(n>=25) advisors FROM ro90 GROUP BY 1),
eng0 AS (SELECT place_id, MIN(DATE(bounds_start_place)) first_eng FROM `numbox-156523.business_intelligence.bi_customer_journey_engagements`
  WHERE place_id IN (SELECT place_id FROM sp) GROUP BY 1),
s AS (SELECT sp.*, calls.calls_pm, adv.advisors FROM sp JOIN calls USING(place_id) JOIN adv USING(place_id) JOIN eng0 USING(place_id)
  WHERE calls.months=7 AND eng0.first_eng <= '2026-05-15' AND adv.advisors>0),
dyer AS (SELECT * FROM s WHERE account_id=(SELECT a FROM dyer_acct)),
pairs AS (SELECT d.place_id dyer_pid, p.place_id peer_pid FROM dyer d JOIN s p
  ON p.account_id != d.account_id AND ABS(p.calls_pm - d.calls_pm) <= 200 AND ABS(p.advisors - d.advisors) <= 3),
allp AS (SELECT place_id FROM dyer UNION DISTINCT SELECT peer_pid FROM pairs),
keymap AS (SELECT place_id, place_id k FROM allp UNION ALL SELECT place_id, 'DYER' FROM dyer),
e AS (SELECT place_id, conversation_id, FORMAT_DATE('%Y-%m', DATE(bounds_start_place)) mo, bounds_start_place bs, bounds_end_place be,
         is_heat_case, is_gold_case, final_csat_band
  FROM `numbox-156523.business_intelligence.bi_customer_journey_engagements`, params
  WHERE place_id IN (SELECT place_id FROM allp) AND DATE(bounds_start_place) BETWEEN params.d0 AND params.d1),
r AS (SELECT place_id, conversation_id, order_number, opened_time_place ot, DATE(opened_time_place) od
  FROM `numbox-156523.product.repair_orders`, params
  WHERE place_id IN (SELECT place_id FROM allp) AND status != 'VOID' AND DATE(opened_time_place) BETWEEN params.d0 AND params.d1
  QUALIFY ROW_NUMBER() OVER (PARTITION BY place_id, order_number ORDER BY last_updated DESC)=1),
v AS (SELECT place_id, conversation_id, od, FORMAT_DATE('%Y-%m', od) mo,
         ROW_NUMBER() OVER (PARTITION BY place_id, conversation_id ORDER BY od) visit_n
  FROM (SELECT DISTINCT place_id, conversation_id, od FROM r)),
delighted AS (SELECT DISTINCT place_id, conversation_id FROM e WHERE is_gold_case OR final_csat_band='Positive'),
heat1 AS (SELECT place_id, conversation_id, mo, be FROM e WHERE is_heat_case
  QUALIFY ROW_NUMBER() OVER (PARTITION BY place_id, conversation_id ORDER BY bs)=1),
heatret AS (SELECT h.place_id, h.conversation_id, h.mo,
    EXISTS(SELECT 1 FROM r WHERE r.place_id=h.place_id AND r.conversation_id=h.conversation_id AND r.ot > h.be) returned
  FROM heat1 h),
facts AS (
  SELECT place_id, mo, 'eng_cust' m, conversation_id id FROM e
  UNION ALL SELECT place_id, mo, 'heat_eng', CONCAT(conversation_id, CAST(bs AS STRING)) FROM e WHERE is_heat_case
  UNION ALL SELECT place_id, mo, 'gold_eng', CONCAT(conversation_id, CAST(bs AS STRING)) FROM e WHERE is_gold_case
  UNION ALL SELECT place_id, mo, 'pos_eng', CONCAT(conversation_id, CAST(bs AS STRING)) FROM e WHERE final_csat_band='Positive'
  UNION ALL SELECT place_id, mo, 'csat_eng', CONCAT(conversation_id, CAST(bs AS STRING)) FROM e WHERE final_csat_band IS NOT NULL
  UNION ALL SELECT place_id, mo, 'heat_cust', conversation_id FROM heatret
  UNION ALL SELECT place_id, mo, 'heat_ret', conversation_id FROM heatret WHERE returned
  UNION ALL SELECT place_id, FORMAT_DATE('%Y-%m', od), 'ros', order_number FROM r
  UNION ALL SELECT place_id, mo, 'visits', CONCAT(conversation_id, CAST(od AS STRING)) FROM v
  UNION ALL SELECT place_id, mo, 'ro_cust', conversation_id FROM v WHERE visit_n=1
  UNION ALL SELECT place_id, mo, 'ret_visits', CONCAT(conversation_id, CAST(od AS STRING)) FROM v WHERE visit_n>=2
  UNION ALL SELECT place_id, mo, 'repeat_cust', conversation_id FROM v WHERE visit_n=2
  UNION ALL SELECT v.place_id, v.mo, 'repeat_delight', v.conversation_id FROM v JOIN delighted d USING(place_id, conversation_id) WHERE v.visit_n=2
  UNION ALL SELECT a.place_id, FORMAT_DATE('%Y-%m', DATE(a.created_on_place)), 'numa_appts', a.appointment_id
    FROM `numbox-156523.product.appointments` a, params
    WHERE a.place_id IN (SELECT place_id FROM allp) AND a.is_from_numa AND a.state='BOOKED'
      AND DATE(a.created_on_place) BETWEEN params.d0 AND params.d1),
rt AS (SELECT place_id, FORMAT_DATE('%Y-%m', DATE(thread_start_ts_place)) mo, avg_first_response_time x
  FROM `numbox-156523.product.responsiveness_v2`, params
  WHERE place_id IN (SELECT place_id FROM allp) AND status='HANDLED' AND avg_first_response_time IS NOT NULL
    AND DATE(thread_start_ts_place) BETWEEN params.d0 AND params.d1),
cnt AS (
  SELECT km.k, IFNULL(f.mo,'ALL') mo, f.m, COUNT(DISTINCT CONCAT(f.place_id, f.id)) n
  FROM facts f JOIN keymap km USING(place_id)
  GROUP BY GROUPING SETS ((km.k, f.mo, f.m), (km.k, f.m))),
rtm AS (
  SELECT km.k, IFNULL(rt.mo,'ALL') mo, COUNT(*) rt_n, APPROX_QUANTILES(rt.x, 100)[OFFSET(50)] rt_med
  FROM rt JOIN keymap km USING(place_id) GROUP BY GROUPING SETS ((km.k, rt.mo), (km.k))),
wide AS (
  SELECT k, mo,
    SUM(IF(m='eng_cust',n,0)) eng_cust, SUM(IF(m='heat_eng',n,0)) heat_eng, SUM(IF(m='gold_eng',n,0)) gold_eng,
    SUM(IF(m='pos_eng',n,0)) pos_eng, SUM(IF(m='csat_eng',n,0)) csat_eng,
    SUM(IF(m='heat_cust',n,0)) heat_cust, SUM(IF(m='heat_ret',n,0)) heat_ret, SUM(IF(m='ros',n,0)) ros,
    SUM(IF(m='visits',n,0)) visits, SUM(IF(m='ro_cust',n,0)) ro_cust, SUM(IF(m='ret_visits',n,0)) ret_visits,
    SUM(IF(m='repeat_cust',n,0)) repeat_cust, SUM(IF(m='repeat_delight',n,0)) repeat_delight, SUM(IF(m='numa_appts',n,0)) numa_appts
  FROM cnt GROUP BY 1,2),
store AS (SELECT w.*, rtm.rt_n, rtm.rt_med FROM wide w LEFT JOIN rtm USING(k, mo)),
peerkeys AS (SELECT DISTINCT peer_pid pid, 'PEERS' pk FROM pairs UNION ALL SELECT peer_pid, CONCAT('PEERS:', dyer_pid) FROM pairs),
peer AS (
  SELECT pk.pk k, s.mo, COUNT(*) stores,
    SUM(eng_cust) eng_cust, SUM(heat_eng) heat_eng, SUM(gold_eng) gold_eng, SUM(pos_eng) pos_eng, SUM(csat_eng) csat_eng,
    SUM(heat_cust) heat_cust, SUM(heat_ret) heat_ret, SUM(ros) ros, SUM(visits) visits, SUM(ro_cust) ro_cust,
    SUM(ret_visits) ret_visits, SUM(repeat_cust) repeat_cust, SUM(repeat_delight) repeat_delight, SUM(numa_appts) numa_appts,
    SUM(rt_n) rt_n, APPROX_QUANTILES(rt_med, 100)[OFFSET(50)] rt_med
  FROM store s JOIN peerkeys pk ON pk.pid = s.k GROUP BY 1,2)
SELECT k, COALESCE((SELECT name FROM sp WHERE place_id=k), k) label, mo, 1 stores, eng_cust, heat_eng, gold_eng, pos_eng, csat_eng, heat_cust, heat_ret, ros, visits, ro_cust, ret_visits, repeat_cust, repeat_delight, numa_appts, rt_n, rt_med
FROM store WHERE k IN (SELECT place_id FROM dyer) OR k='DYER'
UNION ALL
SELECT k, k, mo, stores, eng_cust, heat_eng, gold_eng, pos_eng, csat_eng, heat_cust, heat_ret, ros, visits, ro_cust, ret_visits, repeat_cust, repeat_delight, numa_appts, rt_n, rt_med
FROM peer
ORDER BY k, mo
