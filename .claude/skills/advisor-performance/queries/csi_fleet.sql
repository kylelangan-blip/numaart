WITH cs AS (
  SELECT DATE_TRUNC(DATE(created_on_place), WEEK(MONDAY)) AS week_start,
    place_id IN ({{PLACE_IDS}}) AS fitz,
    predicted_csat, csat_category
  FROM `numbox-156523.product.customer_sentiment`
  WHERE is_latest_result AND predicted_csat IS NOT NULL
    AND created_on >= TIMESTAMP(DATE_TRUNC(DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY), WEEK(MONDAY)))),
agg AS (
  SELECT week_start,
    COUNTIF(fitz) AS fitz_n,
    AVG(IF(fitz, predicted_csat, NULL)) AS fitz_csi,
    AVG(IF(NOT fitz, predicted_csat, NULL)) AS fleet_csi,
    COUNTIF(fitz AND csat_category = 'Positive') / NULLIF(COUNTIF(fitz), 0) * 100 AS fitz_pos,
    COUNTIF(NOT fitz AND csat_category = 'Positive') / NULLIF(COUNTIF(NOT fitz), 0) * 100 AS fleet_pos
  FROM cs
  WHERE week_start >= DATE_TRUNC(DATE_SUB(CURRENT_DATE('{{TZ}}'), INTERVAL 90 DAY), WEEK(MONDAY))
  GROUP BY week_start)
SELECT CAST(week_start AS STRING) AS wk,
  week_start < DATE_TRUNC(CURRENT_DATE('{{TZ}}'), WEEK(MONDAY)) AS full_week,
  fitz_n,
  ROUND(fitz_csi, 1) AS fitz_csi,
  ROUND(fleet_csi, 1) AS fleet_csi,
  ROUND(fitz_pos, 1) AS fitz_pos_pct,
  ROUND(fleet_pos, 1) AS fleet_pos_pct
FROM agg
ORDER BY wk

