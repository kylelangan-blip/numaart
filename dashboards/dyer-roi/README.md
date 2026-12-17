# Dyer Group (FL) — Numa ROI & peer benchmark

Source for the dashboard at https://claude.ai/artifact/VkpP7k7M4FcytjkksPD8KV

- `roi.sql` — per-month metrics (heat cases, heat → new RO, repeat customers with positive LiveCSI / Customer Gold, Numa-booked appointments, median first response, return visits) for Dyer's six service rooftops and their matched peers, May 1, 2026 to today. BigQuery project `numbox-156523`.
- `basis.sql` — peer matching basis: each Dyer store's inbound calls/month (May–Nov avg) and advisor count (≥25 closed ROs in 90 days); peers are other active service stores within ±200 calls and ±3 advisors.
- `index.html` — the dashboard page (Data artifact type).
