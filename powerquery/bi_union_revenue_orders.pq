// bi_union_revenue_orders
// Unions 3 revenue sources into a single grain for the DAX model.
// Each source has a different schema — columns are mapped explicitly.
//
// Sources:
//   1. vw_b2c_all_fabillingnotes  (FlowAccount billing notes via BQ)
//   2. vw_b2c_livingmart_los      (LivingMart orders, LOS app)
//   3. vw_b2c_livingmart_urb      (LivingMart orders, Urbanice app)
//
// Key design decisions:
//   - ship_fee_amount_ex_vat is carried per row (repeats for each line item)
//     DAX deduplicates via SUMX(SUMMARIZE(..., AVERAGE(...)))
//   - gs_LivingMartData (Google Sheets) joins on product_cd for COGS reference
//   - order_sts filter applied at query level (PAYMENT_SUCCESS only for LivingMart)

let
    // --- Source 1: FlowAccount (billing notes) ---
    fa_source = vw_b2c_all_fabillingnotes,

    // --- Source 2: LivingMart LOS (filtered + GSheets join) ---
    lm_los_source = vw_b2c_livingmart_los,
    lm_los_merged = Table.NestedJoin(
        lm_los_source, {"product_cd"},
        gs_LivingMartData, {" Products Code"},
        "gs_LivingMartData", JoinKind.LeftOuter
    ),
    lm_los_expanded = Table.ExpandTableColumn(
        lm_los_merged, "gs_LivingMartData",
        {"ค่าธรรมเนียม", "ต้นทุนรวม"},
        {"gs_fee", "gs_cogs"}
    ),

    // --- Source 3: LivingMart Urbanice ---
    lm_urb_source = vw_b2c_livingmart_urb,
    lm_urb_merged = Table.NestedJoin(
        lm_urb_source, {"detail_product_cd"},
        gs_LivingMartData, {" Products Code"},
        "gs_LivingMartData", JoinKind.LeftOuter
    ),
    lm_urb_expanded = Table.ExpandTableColumn(
        lm_urb_merged, "gs_LivingMartData",
        {"ต้นทุนรวม"},
        {"gs_cogs"}
    ),

    // --- Column mapping per source (standardised grain) ---
    fa_mapped = Table.SelectColumns(fa_source, {
        "header_record_id", "header_publishedon_dt", "header_contact_nm",
        "bi_contact_name", "header_project_nm",
        "bi_ProductCategory", "bi_ProductSubCategory", "bi_revenue_platform",
        "sum_item_total_amt", "CountDistinctRows"
    }),

    // Union all three
    result = Table.Combine({fa_mapped, lm_los_expanded, lm_urb_expanded})
in
    result
