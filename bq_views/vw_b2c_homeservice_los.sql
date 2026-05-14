-- 1. เตรียมข้อมูลบริการ Snapshot ล่าสุด และคำนวณเบื้องต้น
WITH hs_latest AS (
  SELECT
    *,
    -- ปัดเศษและคำนวณค่าธรรมเนียม KTB ล่วงหน้า
    ROUND(total_amt, 2) AS total_amt_r2,
    ROUND(dscnt_amt, 2) AS dscnt_amt_r2,
    ROUND((total_amt * 3) / 103, 2) AS ktb_fee_r2,
    -- Flag สำหรับกรองรายการที่ใช้งานจริง
    booking_sts NOT IN ('EXPIRE_DATE', 'CANCEL', 'PENDING_PAYMENT') AS is_active,
    UPPER(pmnt_mthd) = 'KTBCARD' AS is_ktb
  FROM `your-gcp-project.los.fact_homeservice`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY tran_id ORDER BY date_id DESC) = 1
),
-- 2. คำนวณยอดเงินที่ได้รับจริง (Real Total) หลังหักค่าธรรมเนียมบัตร
hs_realtotal AS (
  SELECT
    * EXCEPT(total_amt_r2, dscnt_amt_r2, ktb_fee_r2, is_active, is_ktb),
    CASE
      WHEN pmnt_mthd IN ('QRCODE', 'SCB EASY') THEN total_amt_r2
      WHEN map_subcat_type = 'Quotation' AND booking_sts = 'PENDING_PAYMENT' THEN total_amt_r2
      WHEN pmnt_mthd = 'KTBCARD' THEN total_amt_r2 - ktb_fee_r2
      ELSE 0
    END AS realtotal,
    dscnt_amt_r2, is_active, is_ktb
  FROM hs_latest
),
-- 3. จัดการส่วนลด, เหรียญ และคำนวณยอดสุทธิ (Net Amount) ทั้งรวม/ถอด VAT
hs_final AS (
  SELECT
    * EXCEPT(dscnt_amt_r2, is_active, is_ktb),
    CASE WHEN is_active THEN ROUND(realtotal, 2) - dscnt_amt_r2 ELSE ROUND(realtotal, 2) END AS discounttotal,
    ABS(CASE WHEN is_ktb AND is_active THEN ROUND(realtotal - burn_coin, 2) ELSE ROUND(realtotal, 2) END) AS delcoin,
    ABS(CASE WHEN is_ktb AND is_active THEN ROUND(realtotal + (realtotal * 3 / 100), 2) ELSE ROUND(realtotal - burn_coin, 2) END) AS netgrandtotal,
    -- คอลัมน์สำหรับ BI Dashboard
    (total_amt - burn_coin - dscnt_amt) AS bi_net_amount,
    ((total_amt - burn_coin - dscnt_amt) / 1.07) AS bi_net_amount_ex_vat
  FROM hs_realtotal
),
-- 4. ดึงข้อมูลผู้ใช้งาน App ล่าสุด
latest_losappuser AS (
  SELECT customer_id, mobile_phone, crtd_dttm, date_id, user_name, user_type
  FROM `your-gcp-project.los.dim_mobile_user`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY date_id DESC) = 1
),
-- 5. ดึงข้อมูลส่วนบุคคล (Demographics)
latest_party AS (
  SELECT party_id, mob_no, dob, age, gndr, mem_sts, mem_crtd_dttm, mem_ref_code, nationality_id
  FROM `your-gcp-project.los.dim_party`
  WHERE party_type_id IN (1, 2)
  QUALIFY ROW_NUMBER() OVER (PARTITION BY party_id ORDER BY date_id DESC) = 1
),
-- 6. ดึงข้อมูลแคมเปญเฉพาะกลุ่ม Home Service (book_cat_id 4)
latest_hs_campaigns AS (
  SELECT *
  FROM `your-gcp-project.los.fact_campaigns`
  WHERE book_cat_id = 4
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id, promo_id ORDER BY date_id DESC) = 1
),
-- 7. คำนวณ Margin และ Cost ตามเงื่อนไขของแต่ละ Provider
hs_commission as (
  select 
    provider_id, provider_nm,
    -- กำหนด % กำไรตาม Provider ID
    (case
      when provider_id in ('2','7') then 0.10
      when provider_id = '52' then 0.15
      when provider_id = '45' then 0.30
      when provider_id = '57' then 0.15
      when provider_id = '34' then 0.10
      when provider_id = '41' then 0.10
      else 0
    end) as hs_margin,
    -- กำหนด % ต้นทุน
    (case
      when provider_id in ('2','7') then 0.90
      when provider_id = '52' then 0.85
      when provider_id = '45' then 0.70
      when provider_id = '57' then 0.90
      when provider_id = '34' then 0.90
      when provider_id = '41' then 0.90
      else 0
    end) as hs_cost
  from hs_final
  group by provider_id, provider_nm, hs_margin, hs_cost
)
-- 8. รวมข้อมูลทุกมิติและแสดงผลพร้อม Filter รายการยกเลิกออก
SELECT
  a.*,
  c.hs_margin, c.hs_cost,
  a.realtotal * hs_margin as expected_margin,
  a.realtotal * hs_cost as total_cost,
  a.total_amt - a.burn_coin - a.dscnt_amt as net_amount,
  e.user_type, e.mobile_phone, e.user_name, e.crtd_dttm AS mobile_crtd_dttm,
  f.* EXCEPT(party_id),
  b.min_spending_amt AS campaign_min_spending_amt,
  b.promo_nm AS campaign_promo_nm,
  b.promo_cd AS campaign_promo_cd,
  b.promo_desc AS campaign_promo_desc,
  b.max_dscnt_amt AS campaign_max_dscnt_amt,
  b.promo_dscnt_amt AS campaign_promo_dscnt_amt,
  b.promo_dscnt_type AS campaign_promo_dscnt_type,
  b.promo_dscnt_type_nm AS campaign_promo_dscnt_type_nm,
  b.promo_type AS campaign_promo_type,
  b.promo_type_nm AS campaign_promo_type_nm,
  b.promo_start_dttm AS campaign_promo_start_dttm,
  b.promo_end_dttm AS campaign_promo_end_dttm
FROM hs_final a
LEFT JOIN hs_commission c on a.provider_id = c.provider_id
LEFT JOIN latest_losappuser e ON CAST(e.customer_id AS STRING) = CAST(a.crtd_by AS STRING)
LEFT JOIN latest_party f ON f.party_id = e.user_name
LEFT JOIN latest_hs_campaigns b ON CAST(b.promo_id AS STRING) = CAST(a.promo_id AS STRING)
WHERE a.booking_sts IN ('COMPLETE', 'CONFIRM', 'INPROGRESS', 'PENDING')
  AND NOT (
       STRPOS(a.service_no, 'cancel') > 0 OR STRPOS(a.service_no, 'refund') > 0
    OR STRPOS(a.service_no, 'ยกเลิก') > 0 OR STRPOS(a.service_no, 'คืนเงิน') > 0
    OR STRPOS(a.service_no, 'Cancel') > 0 OR STRPOS(a.service_no, 'Refund') > 0
  );