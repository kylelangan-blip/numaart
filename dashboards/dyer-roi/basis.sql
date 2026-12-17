WITH sp AS (SELECT place_id, name, account_id FROM `numbox-156523.product.places` WHERE inbox_type='AUTO_SERVICE' AND status='ACTIVE'),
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
  WHERE calls.months=7 AND eng0.first_eng <= '2026-05-15' AND adv.advisors>0)
SELECT d.place_id, d.name store, ROUND(d.calls_pm) calls_pm, d.advisors, COUNT(p.place_id) peers,
  ROUND(AVG(p.calls_pm)) peer_calls_pm, ROUND(AVG(p.advisors),1) peer_advisors
FROM s d JOIN s p ON p.account_id != d.account_id AND ABS(p.calls_pm - d.calls_pm) <= 200 AND ABS(p.advisors - d.advisors) <= 3
WHERE d.account_id='ccb98896-428e-11f1-b0b8-732f0b342215'
GROUP BY 1,2,3,4 ORDER BY calls_pm DESC
