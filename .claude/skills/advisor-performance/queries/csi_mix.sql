WITH cs AS (
  SELECT engagement_id, conversation_id, predicted_csat, csat_category, topic_list, bounds_start, bounds_end,
    CASE WHEN DATE_TRUNC(DATE(created_on_place), WEEK(MONDAY)) BETWEEN DATE_TRUNC(DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY), WEEK(MONDAY))
            AND DATE_ADD(DATE_TRUNC(DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY), WEEK(MONDAY)), INTERVAL 3 WEEK) THEN 'early'
         WHEN DATE_TRUNC(DATE(created_on_place), WEEK(MONDAY)) >= DATE_SUB(DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)), INTERVAL 4 WEEK)
          AND DATE_TRUNC(DATE(created_on_place), WEEK(MONDAY)) < DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)) THEN 'late' ELSE 'mid' END AS period
  FROM `numbox-156523.product.customer_sentiment`
  WHERE is_latest_result AND place_id IN ({{PLACE_IDS}})
    AND created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 100 DAY) AND predicted_csat IS NOT NULL),
m AS (
  SELECT conversation_id, created_on, is_inbound, sender_type,
    CASE WHEN content LIKE '%feedback is extremely important%' OR content LIKE '%Thanks so much for choosing Fitzgerald%' OR content LIKE '%leave us a review%' THEN 'review'
         WHEN content LIKE '%just checking in to ensure all is well%' THEN 'checkin' END AS auto
  FROM `numbox-156523.product.messages`
  WHERE place_id IN ({{PLACE_IDS}})
    AND created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 105 DAY) AND NOT _is_deleted),
eng AS (
  SELECT cs.engagement_id, ANY_VALUE(cs.period) period, ANY_VALUE(cs.predicted_csat) csat, ANY_VALUE(cs.csat_category) cat, ANY_VALUE(cs.topic_list) topics,
    LOGICAL_OR(m.auto = 'review') has_review, LOGICAL_OR(m.auto = 'checkin') has_checkin,
    COUNTIF(m.is_inbound) cin, COUNTIF(NOT m.is_inbound AND m.sender_type = 'Staff') staff, COUNT(m.created_on) msgs
  FROM cs LEFT JOIN m ON m.conversation_id = cs.conversation_id AND m.created_on BETWEEN TIMESTAMP(cs.bounds_start) AND TIMESTAMP(cs.bounds_end)
  WHERE cs.period != 'mid'
  GROUP BY 1),
o AS (
  SELECT 'all' sec, period, 'All conversations' d, COUNT(*) n, AVG(csat) csi, COUNTIF(cat='Positive') pos FROM eng GROUP BY 1,2,3
  UNION ALL SELECT 'mix', period,
    CASE WHEN cin > 0 AND staff > 0 THEN 'Two-way: customer and staff texted'
         WHEN cin > 0 THEN 'Customer texted, no staff text'
         WHEN msgs = 0 THEN 'Call only, no texts'
         WHEN staff > 0 THEN 'Staff texted, customer never replied'
         ELSE 'Automated texts only, no reply' END,
    COUNT(*), AVG(csat), COUNTIF(cat='Positive') FROM eng GROUP BY 1,2,3
  UNION ALL SELECT 'auto', period, CASE WHEN has_checkin THEN 'Includes 4-day check-in' WHEN has_review THEN 'Includes review request' ELSE 'Neither automation' END,
    COUNT(*), AVG(csat), COUNTIF(cat='Positive') FROM eng GROUP BY 1,2,3
  UNION ALL SELECT 'topic', period, INITCAP(LOWER(REPLACE(t, '-', ' '))), COUNT(*), AVG(csat), COUNTIF(cat='Positive') FROM eng, UNNEST(topics) t GROUP BY 1,2,3)
SELECT CONCAT(sec,'|',period,'|',d) AS key, sec, period, d, n, ROUND(csi, 1) AS csi, ROUND(pos/n*100, 1) AS pos_pct,
  ROUND(n / SUM(IF(sec IN ('mix','all'), n, NULL)) OVER (PARTITION BY sec, period) * 100, 1) AS share_pct
FROM o
WHERE sec != 'topic' OR n >= 25
ORDER BY sec, d, period
