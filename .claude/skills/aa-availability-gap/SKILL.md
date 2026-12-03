---
name: aa-availability-gap
description: Build or refresh the live AA Availability Gap dashboard — for every Appointment Agent (AA) account and every service, the connected scheduler's next available appointment and average days to first open slot, next to the average time customers ask to book, and the gap between them. Use when the user asks about scheduler availability vs requested times, "next available appointment" per account, capacity gaps by service, why AA bookings fail on timing, or wants this for one dealer or the whole AA book.
---

# AA availability gap

Live Data-type dashboard over BigQuery project `numbox-156523`. Reference build: https://claude.ai/artifact/XvCDKubQNHqJ9CD5dyomug (Dec 2026, all AA accounts, 30 days).

## Sources

| Side | Table | What it gives |
|---|---|---|
| Scheduler | `agents.agents_timeslots` | Every timeslot lookup the AA made against the connected scheduler: `services` (JSON array), `first_slot_at` (true min over returned slots), `timeslot_count`, `is_success`. ~30 days retained. |
| Customer | `agents.booking_demand_by_slot` | One row per `book_appointment` tool call: `appointment_time_raw` (ISO with offset) is the time the customer asked for; `was_timeslot_accepted` = DMS confirmed it. |
| Scheduler name | `numbox_public.appointment_agent_settings.active_integration_id` → `active_integration` → `available_integration.name` | XTime, Tekion APC, DealerFX, Numa scheduler. |
| Account | `product.places` (+ `numbox_public.place_group`) | Name, group, `reporting_timezone`. |

Session ids join the two sides 100%. Services are a clean set (oil change, maintenance, tire rotation, diagnostic, recall, brakes, …).

## Query

`queries/availability_gap.sql`, placeholders:
- `{{DAYS}}` — lookback (30 is the max the timeslot table holds).
- `{{PLACE_FILTER}}` — `TRUE` for every account, or `t.place_id IN ('id1','id2')` for one dealer.

Fill both before storing it in a dataset — a leftover `{{name}}` becomes a dashboard filter. Output ≈ 5,700 rows for all accounts (~145 MB scan), so the page's loader reads every 3,000-row page via `get_query_results`.

## Metric definitions

- **Session start**: first timeslot lookup of the session for that service.
- **Next available**: `first_slot_at` from the most recent successful lookup for that account × service, in store time. Flagged `stale` when that slot has already passed.
- **Scheduler avg days out**: per session × service, earliest offered slot − session start; averaged.
- **Customer avg days out**: first `book_appointment` time of the session − session start; averaged. Avg time of day and most common hour from the same call.
- **Gap** = scheduler avg − customer avg. > 0 means the first opening is later than customers want (capacity short for that service).
- **First ask refused %**: first requested time not confirmed by the DMS.
- Rows need ≥ 5 sessions.

Caveat to state: the customer time is captured when the agent books, after it has offered slots, so requests lean toward offered times. Fleet-wide (Dec 2026) customers ask ~1 day later than the first open slot; positive gaps are the outliers worth chasing.

## Build

1. `Artifact` quickstart `intent: "other"` → Data type, title "AA Availability Gap".
2. One `ArtifactData` batch: `dash/meta {title}`, `dash/settings {updates: "hour"}`, `datasets/gap` (`source.kind: "call"`, connector `Google Cloud BigQuery`, tool `execute_sql_readonly`, args `{projectId, query, timeoutMs: 110000}`, `langs: {query: "sql"}`), `files/index.html` = `{text: assets/index.html}`.
3. Read `data/users/me` `check` / `runs` until `passed`.
