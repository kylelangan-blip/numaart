---
name: advisor-performance
description: Build a live Advisor Performance dashboard for a Numa dealer group — per unique closed RO and per service advisor, over the last 90 days: texts in/out, calls in/out, customer and staff response time, ignored conversations, call score and LiveCSI, with weekly trends, advisor rankings, an advisor-by-week grid, and a Drivers section explaining why ignored conversations and LiveCSI moved. Use when the user says "advisor performance", asks for per-RO or per-advisor communication metrics, an RO communication report, or wants to see ignored texts / response times / LiveCSI by advisor for a dealer or dealer group.
---

# Advisor performance

Builds a Data-type artifact (dashboard) whose numbers come from live BigQuery queries in project `numbox-156523`. Reference build: the Fitzgerald Rockville dashboard (Nov 2026).

## 1. Find the rooftops

```sql
SELECT pg.id place_group_id, pg.name pg_name, p.id place_id, p.name place_name
FROM `numbox-156523.numbox_public.place` p
JOIN `numbox-156523.numbox_public.place_group` pg ON pg.id = p.place_group_id
WHERE LOWER(pg.name) LIKE '%<dealer>%' OR LOWER(p.name) LIKE '%<dealer>%'
```
- Use the service rooftops' `place_id`s. A group can be split across several place_groups, and a rooftop can sit under the wrong group, so filter by place_id.
- Confirm each rooftop has closed ROs in `product.repair_orders` (status `COMPLETE`) in the last 90 days. Leave out any with none and say so on the page.
- Time zone: `product.places.reporting_timezone` (Fitzgerald = `America/New_York`).

## 2. Fill the queries

`queries/` holds four SQL files with two placeholders:
- `{{PLACE_IDS}}` → comma-separated quoted ids, e.g. `'id1','id2'`
- `{{TZ}}` → the IANA time zone

| File | Dataset id | What it returns |
|---|---|---|
| `ro_metrics.sql` | `ro` | Per-RO metrics rolled up by week × rooftop × advisor (grouping sets: `wpa`, `pa`, `wp`, `p`, `w`, `all`), with per-RO rates, response time median/avg, ignored ROs, call score, LiveCSI. ~16 GB scan. |
| `drivers.sql` | `drivers` | Ignored texts by advisor, preceding store message, timing, topic; LiveCSI per RO by reply speed. First 4 vs last 4 full weeks. ~16 GB. |
| `csi_mix.sql` | `csi_mix` | LiveCSI engagements by conversation type, topic, and new automations. ~7 GB. |
| `csi_fleet.sql` | `csi_fleet` | Weekly LiveCSI for the group vs every other Numa dealer. ~2 GB. |

Dealer-specific bits to adapt before use:
- `drivers.sql` and `csi_mix.sql` recognize two Fitzgerald automations by text ("feedback is extremely important" / "Thanks so much for choosing Fitzgerald" = review request; "just checking in to ensure all is well" = 4-day check-in) and the advisor intro ("This is your service advisor"). For another dealer, look at their `SCHEDULED_AUTOMATION` templates first:
  ```sql
  SELECT LEFT(content, 90) tpl, COUNT(*) n, MIN(created_on) first_seen FROM `numbox-156523.product.messages`
  WHERE place_id IN ({{PLACE_IDS}}) AND created_on >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 90 DAY)
    AND NOT is_inbound AND send_reason_category = 'SCHEDULED_AUTOMATION' GROUP BY 1 ORDER BY n DESC LIMIT 30
  ```
  and update the `LIKE` patterns.
- Run each query once yourself (execute_sql_readonly, long timeout) before writing the dashboard.

## 3. Build the dashboard

1. `Artifact` `action: "quickstart"`, `intent: "other"` → start from the **Data** type (`type_url` it returns), `title` = "<Dealer> RO Communication Report", `auto_open: "after_first_write"`.
2. Read the type's `artifact-type/reference/sources.md`, `design-defaults.md`, `one-writer.md`.
3. One `ArtifactData` batch:
   - `dash/meta` `{title}`; `dash/settings` `{updates: "day"}` (the queries are heavy; a daily refresh is enough).
   - `datasets/<id>` for each query: `{title, description, source:{kind:"call", connector:"Google Cloud BigQuery", tool:"execute_sql_readonly", args:{projectId:"numbox-156523", query, timeoutMs:110000}}, langs:{query:"sql"}}`.
   - `files/index.html` from `assets/index.html`. Edit its static text for the dealer: `<h1>`, the scope line (rooftop names, excluded rooftops), the Rooftop `<select>` options (must equal `product.places.name`), and the Drivers notes that name the automations and their start dates.
4. Read `data/users/me` (`check`, `runs`) until `passed`; fix anything in `runs`.

## 4. Metric definitions (keep consistent)

- **Unique closed RO**: status COMPLETE, close date in the last 90 days (store time), deduped by rooftop + RO number, credited to `employee_user_id`.
- **RO window**: RO open → 24 h after close, cut at the same customer's next RO.
- **Texts**: SMS/MMS in the RO's conversation; outbound split staff vs automated (`sender_type`).
- **Calls**: outbound = `product.outbound_calls` by conversation; inbound = `product.inbound_calls` matched by `participant_id` = the conversation's `customer_participant_id` (~92% match).
- **Staff response**: first text of a customer run → next staff text or outbound call, any staff member; automated messages don't stop the clock; clock minutes. Median and average both shown (average is dominated by overnight gaps).
- **Customer response**: first text of an outbound run → customer's next text, within 7 days.
- **Ignored**: a substantive customer text (not ok/thanks/reaction) with no later staff text or call.
- **Call score**: avg of `product.transcript_score.rating` (1–5) per transcript, averaged per RO; only person-answered calls are scored (~1 in 5 ROs).
- **LiveCSI**: `product.customer_sentiment.predicted_csat`, `is_latest_result`, engagements starting in the RO window, averaged per RO (~half of ROs).

## 5. Known findings to check for

- Fleet-wide LiveCSI stepped down ~2.5–3 pts the week of Oct 5, 2026 (scoring change). Compare to `csi_fleet` before blaming the dealer.
- Ignored counts include many sign-offs; use the `coaching-report` skill to separate texts that needed a reply.
- ROs closing later than before (open→close hours) pushes pickup-day texting into the RO window.

## Hand-over

Say what the page shows, that queries run with each viewer's own BigQuery access (they need read on `numbox-156523`), the daily refresh, and the PDF export note: the export prints one long page at the on-screen width (no landscape); the page has a print layout that scales charts and the table to fit.
