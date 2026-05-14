# bi-b2c-sales-performance

Power BI report for B2C revenue performance — covering LivingMart, Home Services, and First-Mile delivery channels across LivingOS and Urbanice platforms.

---

## Data flow

```
Source Systems
  FlowAccount API · LivingOS App DB · Urbanice App DB · Google Sheets
          │
          │  (ingest via Prefect v3 → GCS → ETL → BigQuery)
          ▼
BigQuery — bi dataset (Analytic / View Layer)
  ├── vw_b2c_all_fabillingnotes                ← FlowAccount billing notes
  ├── vw_b2c_livingmart_los                    ← LivingMart orders (LOS app)
  ├── vw_b2c_livingmart_urb                    ← LivingMart orders (Urbanice app)
  ├── vw_b2c_homeservice_los                   ← Home service bookings
  ├── vw_b2c_firstmile_los                     ← First-mile delivery (Flash Express)
  ├── vw_los_appuser_profile_by_consent_deletion  ← LOS app user profiles
  └── vw_urb_mobileapp_user                    ← Urbanice app user profiles
          │
          │  Power BI — Import Mode (scheduled daily refresh)
          ▼
Power Query (M) — Transformation Layer
  ├── bi_union_revenue_orders   ← UNION 6 revenue sources → single grain
  │                                + LEFT JOIN gs_LivingMartData (COGS ref)
  └── bi_union_appuser          ← UNION LOS + Urbanice users
          │
          ▼
DAX Semantic Layer (Calculated Tables)
  ├── bi_union_revenue_orders   ← materialised union with column mapping
  ├── bi_union_appuser          ← materialised user union
  ├── b2c_metric_selector       ← DATATABLE for dynamic metric slicer
  ├── DateMaster                ← single date table (2021 → today)
  └── Cohort_Months After       ← GENERATESERIES(0,12,1) cohort axis
          │
          ▼
DAX Measures
  ├── revenue_metrics.dax       ← net amount, COGS, P&L, YTD, shipping fee dedup
  ├── customer_metrics.dax      ← paid users, orders, recency, water metrics, metric switch
  └── cohort_retention.dax      ← lifecycle segments, cohort retention %
```

---

## Report pages

| Page | Key visuals |
|---|---|
| B2C Revenue Overview | YTD KPIs · sales by date (multi-metric bar) · by platform & product category (donut) |
| B2C Revenue by Products | By subcategory & date (stacked bar) · by provider (bar) · dynamic metric slicer |
| Customer Purchases — Drinking Water | Lifecycle segment (stacked bar) · churn segment · cohort retention heatmap |
| B2C Sales Performance Detail | Full drill-down matrix: product item × date × all metrics |
| Description | Metric definitions · business logic · segment rules |

---

## Key mechanics

### 1. Multi-source UNION with column mapping (DAX Calculated Table)
`bi_union_revenue_orders` unions **6 revenue sources** with different schemas — FlowAccount, First-Mile, Home Services, LivingMart LOS, LivingMart URB, and Ads (Google Sheets). Each source maps its columns explicitly via `SELECTCOLUMNS` before `UNION`, so the DAX model sees one uniform grain.

### 2. Shipping fee dedup via SUMX(SUMMARIZE)
`ship_fee_amount_ex_vat` repeats on every line item row for LOS orders. Direct `SUM` over-counts. Pattern used:
```dax
SUMX(
    SUMMARIZE(bi_union_revenue_orders, bi_union_revenue_orders[orderh_id],
        "shipping", AVERAGE(bi_union_revenue_orders[ship_fee_amount_ex_vat])),
    [shipping]
)
```

### 3. Hybrid data source (BQ views + Google Sheets)
`gs_LivingMartData` (COGS reference) and `gs_AdsRevenue` join into the Power Query layer alongside BQ views. Demonstrates mixing a cloud DWH with external spreadsheet sources in a single model without a separate ingestion pipeline.

### 4. Customer lifecycle segmentation (DAX)
New / Retained / Existing / Churned computed per calendar month using `CALCULATETABLE` + `INTERSECT` / `EXCEPT` pattern, iterated with `SUMX` over `VALUES(DateMaster[MonthStart])`.

```dax
-- Retained = purchased last month AND this month
COUNTROWS(INTERSECT(CurrSet, PrevSet))

-- New = purchased this month, never before
COUNTROWS(EXCEPT(CurrSet, EverBefore))
```

### 5. Cohort retention heatmap (DAX)
`bi_CustomerRetention %` uses `Cohort_Months After` (`GENERATESERIES(0,12,1)`) as the column axis. For each cell: `INTERSECT(cohort_customers, returning_customers_in_offset_month)` divided by cohort size.

### 6. Dynamic metric slicer (DAX)
`b2c_metric_selector` is a `DATATABLE` with 7 metric names. `bi_b2c_metrics` reads `SELECTEDVALUE([metric_name])` and returns the matching measure via `SWITCH`. A single visual shows any metric without duplicating the visual layer.

---

## Repo structure

```
bi-b2c-sales-performance/
│
├── README.md
│
├── bq_views/                                   ← BigQuery SQL (analytic / view layer)
│   ├── vw_b2c_all_fabillingnotes.sql           ← FlowAccount billing notes; dynamic date params + lookback
│   ├── vw_b2c_livingmart_los.sql               ← LivingMart LOS; multi-CTE enrichment + campaign join
│   ├── vw_b2c_livingmart_urb.sql               ← LivingMart Urbanice; Odoo → financial mart
│   ├── vw_b2c_homeservice_los.sql              ← Home services; KTB fee calc + QUALIFY dedup
│   ├── vw_b2c_firstmile_los.sql                ← First-mile delivery; QUALIFY dedup pattern
│   ├── vw_los_appuser_profile_by_consent_deletion.sql  ← User lifecycle + PDPA consent mart
│   └── vw_urb_mobileapp_user.sql               ← Urbanice user demographic dedup mart
│
├── powerquery/                                 ← Power Query M transformations
│   ├── bi_union_revenue_orders.pq              ← UNION 6 sources + GSheets COGS join
│   └── bi_union_appuser.pq                     ← UNION LOS + Urbanice users
│
├── dax/
│   ├── calculated_tables/                      ← Tables materialised in the DAX model
│   │   ├── bi_union_revenue_orders.dax         ← 6-source UNION with explicit column mapping per source
│   │   ├── bi_union_appuser.dax                ← LOS + Urbanice user union
│   │   └── b2c_metric_selector.dax             ← DATATABLE slicer + DateMaster + Cohort_Months After
│   │
│   └── measures/                               ← DAX measures (presentation logic only)
│       ├── revenue_metrics.dax                 ← net amount, COGS, P&L, YTD, shipping fee dedup
│       ├── customer_metrics.dax                ← orders, paid users, recency, water metrics, bi_b2c_metrics switch
│       └── cohort_retention.dax                ← lifecycle segments (New/Retained/Existing/Churned) + cohort %
│
└── docs/
    ├── data_flow.md                            ← Layer-by-layer architecture + design decisions
    └── screenshots/
        ├── dashboard_redacted.pdf              ← Full report (5 pages, numeric values redacted)
        └── mockup_dashboard.html               ← Interactive mockup (sanitised, no real data)
```

---

## Design decisions

**Why Import Mode (not DirectQuery)?**
BigQuery charges per bytes scanned. Import Mode runs one scheduled refresh daily, caching results in Power BI memory. All DAX calculations run in-memory — no BQ cost per visual interaction.

**Why UNION in DAX Calculated Table (not Power Query)?**
The 6 sources have heterogeneous schemas. Mapping in `SELECTCOLUMNS` at the DAX layer keeps M queries simple and documents each source's column mapping explicitly in one place.

**Why ship_fee dedup via SUMX(SUMMARIZE)?**
`ship_fee_amount_ex_vat` repeats on every line item for the same order in LOS data. `SUM` over-counts. `SUMX(SUMMARIZE(..., AVERAGE(...)))` collapses to one value per `orderh_id` before aggregating.

**Why Google Sheets join in Power Query (not BQ)?**
COGS for LivingMart and Ads revenue are maintained by the ops team in shared spreadsheets, not ingested into BQ. Joining in Power Query avoids a separate BQ table with manual refresh dependencies.

**Why DAX measures reference only the unified tables?**
All measures are written against `bi_union_revenue_orders` and `bi_union_appuser` — never directly against source views. Adding a new revenue source only requires updating the UNION expression, not rewriting measures.

---

## Stack

| Layer | Technology |
|---|---|
| Data warehouse | Google BigQuery |
| Ingestion | Prefect v3, Python, GCS |
| Analytic views | BigQuery SQL (bi dataset) |
| BI transformation | Power Query (M) |
| Semantic layer | DAX — presentation logic only |
| Report | Power BI Desktop (Import Mode) |
| External data | Google Sheets (COGS + Ads reference) |
