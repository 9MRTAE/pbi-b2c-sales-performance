// bi_union_appuser
// Unions LOS and Urbanice app user profiles for cross-platform
// demographic and lifecycle analysis.
//
// Sources:
//   - vw_los_appuser_profile_by_consent_deletion  (BQ native query)
//   - vw_urb_mobileapp_user                       (BQ native query)
//
// Design decisions:
//   - Column selection happens here to control schema before UNION
//   - Urbanice does not have marketing consent tracking
//     → mkt_consent filled as "decline" at the DAX layer (bi_union_appuser table)
//   - gender mapping (M/F/Unknown) standardised at view level
//   - This query feeds the bi_union_appuser calculated table in DAX

let
    // --- Source 1: LivingOS App users ---
    los_source = vw_los_appuser_profile_by_consent_deletion,
    los_selected = Table.SelectColumns(los_source, {
        "customer_id",
        "user_type",
        "age",
        "gndr",             -- mapped to "gender" in DAX UNION
        "register_crtd_dttm",
        "deleted_flag",
        "uconsent_sts"
    }),
    los_renamed = Table.RenameColumns(los_selected, {
        {"gndr",             "gender"},
        {"register_crtd_dttm", "register_date"},
        {"deleted_flag",     "is_deleted"},
        {"uconsent_sts",     "mkt_consent"}
    }),
    los_with_platform = Table.AddColumn(los_renamed, "platform", each "LivingOS App"),

    // --- Source 2: Urbanice App users ---
    urb_source = vw_urb_mobileapp_user,
    urb_selected = Table.SelectColumns(urb_source, {
        "urb_user_id",
        "bi_age",
        "gender",
        "crtd_date"
    }),
    urb_renamed = Table.RenameColumns(urb_selected, {
        {"urb_user_id", "customer_id"},
        {"bi_age",      "age"},
        {"crtd_date",   "register_date"}
    }),
    urb_with_platform = Table.AddColumn(urb_renamed, "platform",    each "Urbanice App"),
    urb_with_type     = Table.AddColumn(urb_with_platform, "user_type",  each "RU"),
    urb_with_deleted  = Table.AddColumn(urb_with_type,    "is_deleted", each 0),
    urb_with_consent  = Table.AddColumn(urb_with_deleted,  "mkt_consent", each "decline"),

    // --- Combine ---
    result = Table.Combine({los_with_platform, urb_with_consent})
in
    result
