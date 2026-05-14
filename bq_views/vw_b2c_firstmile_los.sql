/* 1. เตรียมข้อมูล First Mile และเลือกเฉพาะ Snapshot ล่าสุดรายรายการพัสดุ */
WITH latest_firstmile AS (
  SELECT
    dwh_updt_dttm, date_id, bookh_id, bookd_id, order_no,
    bookh_sts, order_sts, pay_sts, project_id, unit_id, sender_nm,
    sender_mob, packaging_desc, recipient_nm, recipient_mob, total_amt,
    flash_pno, flash_crtd_dttm, service_id, service_nm, receipt_no,
    crtd_dttm, crtd_by, updt_dttm, updt_by, bill_id, tracking_cd,
    flash_hook_id, articlecat_name
  FROM `your-gcp-project.los.fact_firstmile`
  -- เลือก record ล่าสุดโดยแบ่งกลุ่มตามรายการพัสดุ (bookd_id)
  QUALIFY ROW_NUMBER() OVER (PARTITION BY bookd_id ORDER BY date_id DESC) = 1
)
/* 2. ส่วนแสดงผลหลักและการคำนวณยอด Margin / Cost / VAT */
SELECT
  *,
  -- คำนวณยอดกำไร 25% (รวม VAT)
  total_amt * 0.25 as total_margin_inc_vat,
  
  -- คำนวณยอดต้นทุน 75% (รวม VAT)
  total_amt * 0.75 as total_cost_inc_vat,
  
  -- คำนวณยอดขายสุทธิก่อนภาษีมูลค่าเพิ่ม (ถอด VAT 7% ออก)
  SAFE_DIVIDE(total_amt, 1.07) AS total_amt_ex_vat 
FROM latest_firstmile
/* 3. กรองเฉพาะรายการที่สถานะสำเร็จ (จ่ายเงินแล้วหรือรับพัสดุแล้ว) 
   ใช้ LOWER และ IFNULL เพื่อป้องกันความผิดพลาดของข้อมูลที่เป็น NULL หรือพิมพ์เล็ก-ใหญ่ต่างกัน
*/
WHERE LOWER(IFNULL(bookh_sts, '')) IN ('paid', 'picked');