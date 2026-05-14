/* 1. ส่วนกำหนดพารามิเตอร์วันที่ (Dynamic Date Parameters) 
   ใช้สำหรับควบคุมการดึงข้อมูลย้อนหลัง (Lookback) เพื่อป้องกันกรณี Data Pipeline บางวันไม่สมบูรณ์
*/
WITH params AS (
  SELECT
    DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY) AS as_of_date,  -- กำหนดวันที่ต้องการดูข้อมูล (ปกติคือเมื่อวาน)
    1 AS lookback                                          -- จำนวนวันที่ต้องการให้ระบบค้นหา Snapshot ล่าสุดย้อนหลัง
),
/* 2. ส่วนค้นหาวันที่ล่าสุดที่มีข้อมูล (Find Latest Snapshot Date)
   ใช้ Subquery ค้นหาค่า MAX(date_id) ของแต่ละตารางภายในช่วง lookback ที่กำหนด
*/
max_dates AS (
  SELECT
    (SELECT MAX(date_id)
     FROM `your-gcp-project.fac.fact_fabillingnotesinvoice`
     WHERE date_id BETWEEN DATE_SUB(p.as_of_date, INTERVAL p.lookback DAY) AND p.as_of_date
    ) AS max_invoice_date,
    (SELECT MAX(date_id)
     FROM `your-gcp-project.fac.fact_fabillingnotesinvoiceitem`
     WHERE date_id BETWEEN DATE_SUB(p.as_of_date, INTERVAL p.lookback DAY) AND p.as_of_date
    ) AS max_item_date,
    (SELECT MAX(date_id)
     FROM `your-gcp-project.fac.fact_faproduct`
     WHERE date_id BETWEEN DATE_SUB(p.as_of_date, INTERVAL p.lookback DAY) AND p.as_of_date
    ) AS max_product_date
  FROM params p
),
/* 3. ส่วนการดึงข้อมูล Snapshot ล่าสุดจากตารางหลัก (Header, Item, Product Master) */
latest_billing_invoices AS (
  SELECT
    doc_serial, record_id, doc_id, status_nm_th, ref_doc_serial, contact_nm, project_nm,
    publishedon_dt, total_after_dscnt, total_without_vat, grandtotal_amt, reference_doc,
    dwh_crtd_dttm, dwh_updt_dttm
  FROM `your-gcp-project.fac.fact_fabillingnotesinvoice`
  WHERE date_id = (SELECT max_invoice_date FROM max_dates)
),
latest_billing_items AS (
  SELECT
    record_id, product_id, dwh_updt_dttm, item_id, product_cd, product_nm_th, product_nm_en,
    type_nm_th, quantity, price_per_unit, dscnt_amt, total_amt, description, unit_nm_th
  FROM `your-gcp-project.fac.fact_fabillingnotesinvoiceitem`
  WHERE date_id = (SELECT max_item_date FROM max_dates)
    AND item_id IS NOT NULL
),
latest_products AS (
  SELECT
    product_id, product_cd, product_nm_th, product_nm_en, category_cd, category_nm_th
  FROM `your-gcp-project.fac.fact_faproduct`
  WHERE date_id = (SELECT max_product_date FROM max_dates)
),
/* 4. ส่วนการเชื่อมข้อมูล (Joining) และกรองกลุ่มธุรกิจ B2C / Advertising
   ใช้ REGEXP_CONTAINS เพื่อคัดกรอง Keyword ที่เกี่ยวข้องกับงานโฆษณาและ App Platform ต่างๆ
*/
base AS (
  SELECT
    -- Header fields
    BL.doc_serial        AS header_doc_serial,
    BL.record_id         AS header_record_id,
    BL.doc_id            AS header_doc_id,
    BL.status_nm_th      AS header_status_nm_th,
    BL.ref_doc_serial    AS header_ref_doc_serial,
    BL.contact_nm        AS header_contact_nm,
    BL.project_nm        AS header_project_nm,
    BL.publishedon_dt    AS header_publishedon_dt,
    BL.total_after_dscnt AS header_total_after_dscnt,
    BL.total_without_vat AS header_total_without_vat,
    BL.grandtotal_amt    AS header_grandtotal_amt,
    BL.reference_doc     AS header_reference_doc,
    BL.dwh_crtd_dttm     AS header_dwh_crtd_dttm,
    BL.dwh_updt_dttm     AS header_dwh_updt_dttm,
    -- Item fields
    BLD.record_id        AS item_record_id,
    BLD.product_id       AS item_product_id,
    BLD.dwh_updt_dttm    AS item_dwh_updt_dttm,
    BLD.item_id          AS item_item_id,
    BLD.product_cd       AS item_product_code,
    BLD.product_nm_th    AS item_product_nm_th,
    BLD.product_nm_en    AS item_product_nm_en,
    BLD.type_nm_th       AS item_type_nm_th,
    BLD.quantity         AS item_quantity,
    BLD.price_per_unit   AS item_price_per_unit,
    BLD.dscnt_amt        AS item_discount_amt,
    BLD.total_amt        AS item_total_amt,
    BLD.description      AS item_description,
    BLD.unit_nm_th       AS item_unit_nm_th,
    -- Product fields
    PD.product_id        AS fa_product_id,
    PD.product_cd        AS fa_product_cd,
    PD.product_nm_th     AS fa_product_nm_th,
    PD.product_nm_en     AS fa_product_nm_en,
    PD.category_cd       AS fa_category_cd,
    PD.category_nm_th    AS fa_category_nm_th
  FROM latest_billing_invoices BL
  LEFT JOIN latest_billing_items BLD
    ON BL.record_id = BLD.record_id
  LEFT JOIN latest_products PD
    ON PD.product_id = BLD.product_id
  WHERE
       REGEXP_CONTAINS(IFNULL(PD.category_nm_th,''), r'B2C|Advertising')
    OR REGEXP_CONTAINS(IFNULL(BL.project_nm,''),     r'Ads Package|Urbanice|Living ?OS|Splash|โฆษณา|Bottom Ads')
    OR REGEXP_CONTAINS(IFNULL(BLD.product_nm_th,''), r'Banner|Ads|Media|Bottom Ads|โฆษณา|Splash|Push Notification|Benefit Sharing')
    OR REGEXP_CONTAINS(IFNULL(BLD.product_cd,''),    r'LOS-BS|ADS|ADs|ads')
),
/* 5. ส่วนการสร้างคอลัมน์ BI และการทำ Data Normalization (Heavy Transformation)
   - ล้างชื่อคู่ค้า (Clean Contact Name) และ Map เป็นชื่อแบรนด์สากล
   - จัดหมวดหมู่สินค้าหลัก (bi_ProductCategory)
   - ระบุ App Platform (Urbanice / LivingOS)
   - คำนวณยอดรวมภาษี (Incl. VAT)
*/
m_enriched AS (
  SELECT
    b.*,
    -- M-Logic: ล้างคำนำหน้าชื่อบริษัท และทำ Brand Mapping จากภาษาไทยเป็นชื่อมาตรฐาน
    TRIM(
      REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(
      IFNULL(b.header_contact_nm,''), 'บริษัท ', ''), ' จำกัด', ''), '(มหาชน)', ''), 'แฟลช เอ็กซ์เพรส', 'Flash Express'),
      'กู๊ดมูฟ โปรเฟสชั่นแนล เวิลด์วายด์ มูฟเวอร์ส', 'GoodMove'), 'ฮ้อปคาร์', 'HAUP'), 'อาร์แล็คซ์ โซลูชั่นส์', 'RLAX'),
      'เซอร์วิส ฮีโร่ (ประเทศไทย)', 'ServisHero'), 'เน็กซเตอร์ ดิจิตอล แอนด์ โซลูชั่น', 'Q-Chang'), 'พรอมิส (ประเทศไทย)', 'Promise'),
      'ทิปโก้ รีเทล', 'TIPCO'), 'ซีคสเตอร์', 'Seekster'), 'บัลค์ บัลค์', 'BulkBulk'), 'บีนีท', 'Beneat'), 'อีซี่ เดย์ เวลเนส', 'EasyDay')
    ) AS bi_contact_name,
    -- การจัดหมวดหมู่กลุ่มธุรกิจ (Product Categorization)
    CASE
      WHEN STRPOS(IFNULL(b.item_product_nm_th,''), 'Real Estate') > 0 THEN 'Real Estate'
      WHEN (
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Banner') > 0 OR
        STRPOS(IFNULL(b.header_project_nm,''), 'Splash Page') > 0 OR
        STRPOS(IFNULL(b.header_project_nm,''), 'โฆษณา') > 0 OR
        STRPOS(IFNULL(b.header_project_nm,''), 'Broadcast') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Advertising') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'โฆษณา') > 0 OR
        STRPOS(IFNULL(b.fa_category_nm_th,''), 'Advertising') > 0
      ) THEN 'Advertising'
      WHEN (
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Finance') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Insurance') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Rabbit') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Kash Joy') > 0
      ) THEN 'Financial Services'
      WHEN (
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Flash Express') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'ShipPop') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), '1st Mile') > 0
      ) THEN 'Parcel'
      WHEN (
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Living Mart') > 0 OR
        STRPOS(IFNULL(b.fa_category_nm_th,''), 'Living Mart') > 0
      ) THEN 'Living Mart'
      WHEN (
        STRPOS(IFNULL(b.fa_category_nm_th,''), 'Home Service') > 0 OR
        STRPOS(IFNULL(b.fa_category_nm_th,''), 'Benefit Sharing') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Q Chang') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'Commission') > 0 OR
        STRPOS(IFNULL(b.item_product_nm_th,''), 'ขึ้นระบบ') > 0
      ) THEN 'Home Services'
      ELSE 'Advertising'
    END AS bi_ProductCategory,
    -- การระบุ App Platform (Urbanice vs LivingOS app)
    CASE
      WHEN STRPOS(IFNULL(b.item_product_code,''), 'URB') > 0
        OR STRPOS(IFNULL(b.header_project_nm,''), 'Urbanice') > 0
        OR STRPOS(IFNULL(b.item_product_nm_th,''), 'Urbanice') > 0
        OR STRPOS(IFNULL(b.item_description,''), 'Urbanice') > 0
      THEN 'Urbanice app'
      ELSE 'LivingOS app'
    END AS bi_revenue_platform,
    -- คำนวณยอดเงินรวมภาษีมูลค่าเพิ่ม (Gross Amount Calculation)
    IFNULL(b.item_total_amt, 0) * 1.07 AS bi_item_total_amount_incl_vat
  FROM base b
),
/* 6. ส่วนคัดกรองขั้นสุดท้าย (Exclusion Filters) และการระบุหมวดหมู่ย่อย
   ใช้สำหรับกรองข้อมูลที่ไม่ใช่รายได้หลัก, รายการทดสอบ และโครงการเฉพาะที่ไม่ต้องการ
*/
final AS (
  SELECT
    e.*,
    -- ระบุหมวดหมู่ย่อย (Product Sub-Category)
    CASE
      WHEN STRPOS(IFNULL(e.item_product_nm_th,''), 'Benefit') > 0
        OR STRPOS(IFNULL(e.item_product_nm_th,''), 'Commission') > 0
      THEN 'Benefit Sharing'
      WHEN e.bi_ProductCategory = 'Advertising' THEN 'Advertising'
      WHEN e.bi_ProductCategory = 'Real Estate' THEN 'Rent and Sell Agent Service Fee'
      ELSE 'Other'
    END AS bi_ProductSubCategory
  FROM m_enriched e
  WHERE IFNULL(e.item_product_code,'') <> 'LOS-URB-AD2' -- ตัดรายการแถมหรือรหัสที่ไม่เกี่ยวข้อง
    AND IFNULL(e.header_project_nm,'') <> 'Urbanice VMS + Patrol (นิติบุุคลอาคารชุด ศุภาลัย ปาร์ค แคราย - งามวงศ์วาน)'
    AND IFNULL(e.item_product_nm_th,'') NOT IN (
      'Additional Training Online',
      'Product Test',
      'The Living OS - Onsite Training',
      'The Living OS Academy - Training',
      'Theliving OS Enterprise License',
      'ค่าจัดบูธร่วมกับพาร์ทเนอร์'
    )
)
/* 7. การแสดงผลลัพธ์สุดท้าย พร้อมจัดเรียงข้อมูลตามลำดับที่ต้องการ */
SELECT *
FROM final
ORDER BY item_product_nm_th ASC, header_doc_serial ASC;