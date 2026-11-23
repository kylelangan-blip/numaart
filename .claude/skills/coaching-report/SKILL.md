---
name: coaching-report
description: Produce a dealer-facing service texting coaching plan (a Claude Doc) that judges each service advisor by combining ignored-text content, reply speed, first-contact misses and LiveCSI — separating harmless ignored texts (thank-yous, "on my way", reactions) from texts that needed a reply (status questions, ride requests, approvals, problems, scheduling, call-backs). Use when the user says "coaching report", wants to package feedback for a dealer, coach advisors on texting/staff process, or asks which advisors really have a response problem.
---

# Coaching report

Turns 90 days of Numa texting data into a coaching plan with store-wide process fixes and advisor-by-advisor focus areas. Reference build: "Fitzgerald Service Texting Coaching Plan" (Nov 2026). Works well after the `advisor-performance` skill, which explains the LiveCSI and ignored trends.

## The coaching logic

An ignored text only matters if it needed a reply.
- **Low-risk (no reply needed)**: thanks/praise, "on my way"/pickup ETA, reactions and short replies, opt-out/wrong number.
- **Needed a reply**: problem or complaint, approval/price/payment, scheduling, ride request (Lyft, pickup address), call-back request, status question, any other question (contains "?").
- **Missed reply** = a needed-a-reply text with no later staff text or call.

Each advisor lands in one of four buckets, comparing their **last-4-weeks miss rate** and **last-4-weeks LiveCSI** with the store averages:

| | LiveCSI ≥ store | LiveCSI < store |
|---|---|---|
| Miss rate ≤ store | Keep doing (model) | Coach on updates (proactive status, not speed) |
| Miss rate > store | Fix the habit | **Priority** |

Then add context:
- A high ignored count made up mostly of sign-offs, with a high thank-you rate → **not a response problem** (say so explicitly).
- What the misses were (rides, approvals, problems vs. other questions) → the specific coaching ask.
- Median reply on texts that needed a reply and the share answered within 15 minutes.
- First-contact misses: replies to the automated welcome / opt-out notice / advisor intro that got no staff answer.
- LiveCSI change first → last 4 weeks. Check the fleet comparison (`advisor-performance` → `csi_fleet.sql`) first: in Oct 2026 a platform-wide scoring change cut ~2.5 pts everywhere.
- Treat advisors with < 100 ROs as too few to judge. Per-advisor 4-week misses are small numbers, so read them beside the 90-day figures.

## Steps

1. **Rooftops**: find `place_id`s and the time zone as in the `advisor-performance` skill (step 1).
2. **Query**: fill `queries/coach_profile.sql` (`{{PLACE_IDS}}`, `{{TZ}}`; adapt the automation `LIKE` patterns for the dealer, as in `advisor-performance`). Run it with `execute_sql_readonly` (≈16 GB, allow 4 min). It returns one string: `A|…` advisor lines and `C|…` category lines.
3. **Classifier check**: the categories come from keyword rules in the `cat` CTE (AI.CLASSIFY is not enabled on this project). Pull ~150 ignored texts the rules leave as "Other information"/"Other question" and read them. Tighten the rules if a real kind of request is slipping through. Don't quote customer texts with names, phones or addresses in the dealer doc.
4. **Profile**: save the string to a file and run `python3 scripts/profile.py <file>`. It prints the store averages, a table per advisor with the suggested bucket and top missed categories, and `CHART_ROWS` / `CHART_REF` for the chart.
5. **Write the doc** (load the docs skill first; the doc's skeleton is the first call). Sections, in order:
   1. **Summary**: share of needed-a-reply texts answered, why ignored counts overstate the problem, the 2–3 real gaps with numbers, who to coach first and who the models are.
   2. **How to read ignored texts**: table by kind of text: needs a reply? · texts · ignored · % ignored.
   3. **Store-wide process fixes**: a numbered list, each fix with its number (typical: give ride requests an owner; proactive status updates; approvals within the hour; answer replies to automated first messages; acknowledge complaints).
   4. **What is moving LiveCSI**: the fleet vs dealer change, then the dealer-specific drivers (conversation-type mix table from `csi_mix.sql`, reply speed, the new automations).
   5. **Advisor by advisor**: the 2×2 chart, then a table: advisor · store · missed replies 90 days (n of N, %) · what was missed most · median reply · LiveCSI first → last 4 wks · coaching focus (bold **Priority** / **Not a response problem** / **Model** where it applies).
   6. **How this was measured**: the definitions above, the RO window, keyword classification caveat, the date ranges.
6. **Chart**: copy `assets/quadrant_chart.example.jsx` and replace its `rows`/`ref` data with `CHART_ROWS`/`CHART_REF`. Per row add a slug `s`, a label anchor `a` ('start'/'end') and offsets `dx`/`dy`; adjust the axis domains (`x`: 0–16%, `y`: 72–88) to the data; rewrite the title to name the priority advisors. Create it in one batch with the prose replace that fills section 5. Screenshot it, move any overlapping labels with `draft-edit`, then `publish`.
7. **Questions**: leave at most two or three comments where the user's call changes the draft. Typical ones: who will read it (manager only vs advisors), and whether to mention the platform-wide LiveCSI scoring change to the dealer.

## Tone

The doc is written to the dealer's service manager: plain words, numbers in every claim, a specific coaching ask per advisor, and credit for advisors who do well.
