# Data flow — B2C Sales Performance

## Layer overview

```
┌─────────────────────────────────────────────────────────┐
│  Source Systems                                         │
│  FlowAccount API · LivingOS App DB · Urbanice App DB   │
└───────────────────────┬─────────────────────────────────┘
                        │  (ingest via Prefect v3 → GCS → ETL)
                        ▼
┌─────────────────────────────────────────────────────────┐
│  BigQuery — bi dataset (Analytic / View Layer)          │
│                                                         │
│  vw_b2c_all_fabillingnotes                              │
│    └─ FlowAccount billing notes + items                 │
│       QUALIFY dedup · bi_ computed columns              │
│                                                         │
│  vw_b2c_livingmart_los / vw_b2c_livingmart_urb          │
│    └─ LivingMart orders per platform                    │
│       Filter: order_sts = 'PAYMENT_SUCCESS'             │
│                                                         │
│  vw_b2c_homeservice_los · vw_b2c_firstmile_los          │
│    └─ Service & delivery channel views                  │
│                                                         │
│  vw_los_appuser_profile_by_consent_deletion             │
│  vw_urb_mobileapp_user                                  │
│    └─ App user profile views (latest snapshot)          │
└───────────────────────┬─────────────────────────────────┘
                        │  Power BI DirectQuery → Native Query
                        ▼
┌─────────────────────────────────────────────────────────┐
│  Power Query (M) — Transformation Layer                 │
│                                                         │
│  bi_union_revenue_orders                                │
│    UNION(fa_mapped, lm_los_mapped, lm_urb_mapped)       │
│    + LEFT JOIN gs_LivingMartData on product_cd (COGS)   │
│                                                         │
│  bi_union_appuser                                       │
│    UNION(los_users, urb_users)                          │
│                                                         │
│  gs_LivingMartData · gs_AdsRevenue                      │
│    Google Sheets (external cost/ads reference)          │
└───────────────────────┬─────────────────────────────────┘
                        │  Import Mode (scheduled refresh)
                        ▼
┌─────────────────────────────────────────────────────────┐
│  DAX Semantic Layer (Presentation only)                 │
│                                                         │
│  Revenue metrics    net amount, COGS, P&L, YTD          │
│  Customer metrics   paid users, orders, qty             │
│  Lifecycle segment  New / Retained / Existing / Churned │
│  Cohort retention   INTERSECT per month offset          │
│  Dynamic metric     DATATABLE slicer → SWITCH measure   │
└─────────────────────────────────────────────────────────┘
```

## Key design decisions

### Why Import Mode (not DirectQuery)?
BQ query costs scale with data scanned. Import Mode runs one scheduled refresh per day, caching the result set in Power BI. DAX calculations run against the in-memory model — no BQ charge per visual interaction.

### Why UNION in Power Query (not DAX)?
The 3 revenue sources have different column schemas. Mapping happens in M before the model loads — DAX then sees a single uniform table. If mapping were done in DAX, every measure would need `SWITCH(source, ...)` branches.

### Why ship_fee dedup via SUMX(SUMMARIZE)?
`ship_fee_amount_ex_vat` repeats on every line item row for the same order. `SUM` would over-count. `SUMX(SUMMARIZE(..., AVERAGE(...)))` collapses to one value per `orderh_id` before summing.

### Why Google Sheets join in Power Query?
COGS for LivingMart products is maintained by the ops team in a shared spreadsheet, not ingested into BQ. Joining in Power Query avoids a separate BQ table with manual refresh dependencies.
