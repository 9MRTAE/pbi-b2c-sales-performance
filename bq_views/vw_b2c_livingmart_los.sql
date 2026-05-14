/* =================================================================================
   LIVING MART B2C MASTER MART
   - วัตถุประสงค์: รวบรวมข้อมูล Transaction ของ Living Mart เข้ากับ Dimension ต่างๆ
   - ข้อกำหนด: รักษา Schema เดิม 100% เพื่อป้องกัน Report พัง
   ================================================================================= */
-- 1) เลือกข้อมูล Snapshot ล่าสุดของรายการสินค้า (Deduplication)
WITH latest_livingmart AS (
  SELECT *
  FROM `your-gcp-project.los.fact_livingmart_gcp`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY orderd_id ORDER BY date_id DESC) = 1
),
-- 2) เชื่อมโยงเลขที่ออเดอร์กับ Transaction ID ล่าสุด
latest_order AS (
  SELECT order_no, tranh_id, trand_id
  FROM `your-gcp-project.los.fact_livingmart_order`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY order_no ORDER BY date_id DESC) = 1
),
-- 3) ดึงข้อมูลเลขที่ใบแจ้งหนี้ (Invoice) ล่าสุดรายรายการ
latest_invoice AS (
  SELECT ind_id, inh_id, order_no, trand_id
  FROM `your-gcp-project.los.fact_livingmart_invoice`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ind_id ORDER BY date_id DESC) = 1
),
-- 4) ข้อมูลราคาปัจจุบันและราคาตั้งต้น (Original Price) ของสินค้า
latest_product_price AS (
  SELECT product_id, product_price_id, product_price, original_price
  FROM `your-gcp-project.los.dim_product_price`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id, product_price_id ORDER BY date_id DESC) = 1
),
-- 5) ข้อมูล Master ของสินค้า (รหัสและชื่อสินค้า)
latest_product AS (
  SELECT product_id, product_cd, product_name_en, product_name_th, product_sub_cat_id
  FROM `your-gcp-project.los.dim_product`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY date_id DESC) = 1
),
-- 6) จัดการกลุ่มสินค้า "น้ำดื่ม" (Drinking Water) ให้เป็นมาตรฐานเดียวกัน
latest_product_sub_cat AS (
  SELECT product_sub_cat_id, 
  case 
    when lower(product_sub_cat_nm_en) like '%drinking water%' then 'Drinking Water'
    when lower(product_sub_cat_nm_en) like '%mineral water%' then 'Drinking Water' 
    when lower(product_sub_cat_nm_en) like '%fiji water%' then 'Drinking Water' 
    else product_sub_cat_nm_en 
    end as product_sub_cat_nm_en,
  product_cat_id
  FROM `your-gcp-project.los.dim_product_sub_cat`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_sub_cat_id ORDER BY date_id DESC) = 1
),
-- 7) ข้อมูลหมวดหมู่หลักของสินค้า
latest_product_cat AS (
  SELECT product_cat_id, product_cat_nm_en
  FROM `your-gcp-project.los.dim_product_cat`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_cat_id ORDER BY date_id DESC) = 1
),
-- 8) ข้อมูลผู้ใช้งานแอป (Mobile User) และประเภทสมาชิก
latest_mobile_user AS (
  SELECT customer_id, user_type, mobile_phone, user_name, crtd_dttm AS mobile_crtd_dttm
  FROM `your-gcp-project.los.dim_mobile_user`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY date_id DESC) = 1
),
-- 9) ข้อมูลโปรไฟล์บุคคล (Demographics) เช่น อายุ, เพศ
latest_party AS (
  SELECT party_id, mob_no, dob, age, gndr, mem_sts, mem_crtd_dttm, mem_ref_code, nationality_id
  FROM `your-gcp-project.los.dim_party`
  WHERE party_type_id IN (1, 2)
  QUALIFY ROW_NUMBER() OVER (PARTITION BY party_id ORDER BY date_id DESC) = 1
),
-- 10) ข้อมูลแคมเปญการตลาดเฉพาะ Living Mart (book_cat_id = 3)
latest_campaign AS (
  SELECT 
    product_id, 
    promo_id, 
    promo_start_dttm, 
    promo_end_dttm, 
    promo_dscnt_amt,
    promo_dscnt_type, 
    promo_dscnt_type_nm, 
    max_dscnt_amt
  FROM `your-gcp-project.los.fact_campaigns`
  WHERE book_cat_id = 3
  QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id, promo_id ORDER BY date_id DESC) = 1
)
/* =================================================================================
   MAIN SELECT & BUSINESS LOGIC
   รวมข้อมูลทุกตารางเข้าด้วยกัน และคำนวณฟิลด์เฉพาะทางสำหรับการวิเคราะห์ (BI)
   ================================================================================= */
SELECT
  -- Dimension columns
  d.product_cat_nm_en,
  c.product_sub_cat_nm_en,
  b.product_cd,
  b.product_name_en,
  b.product_name_th,
  g.product_price AS product_price_per_unit,
  g.product_price AS product_unit_price,
  g.original_price AS product_ori_price,
  
  -- LivingMart fact columns
  lm.dwh_crtd_dttm,
  lm.dwh_updt_dttm,
  lm.date_id,
  lm.orderh_id,
  lm.orderd_id,
  lm.store_id,
  lm.product_id,
  lm.product_price_id,
  lm.unit_id,
  lm.project_id,
  lm.project_cd,
  lm.project_nm,
  lm.order_no,
  lm.order_sts,
  lm.order_dttm,
  lm.pmnt_mthd,
  lm.order_qty,
  lm.order_amt,
  lm.total_qty,
  lm.total_amt,
  lm.ref_cus_id,
  lm.tracking_no,
  lm.tax_phone_no,
  lm.tax_contact_nm,
  lm.tax_contact_nm AS customer_nm,
  lm.store_nm_th,
  lm.store_nm_en,
  lm.order_shop_id,
  lm.order_shop_no,
  lm.order_shop_sts,
  lm.store_shipping_price,
  lm.shop_total_amt,
  lm.shop_totaldscnt_amt,
  lm.shop_totaldscnted_amt,
  lm.shop_fee_amt,
  lm.shop_feedscnt_amt,
  lm.shop_feedscnted_amt,
  lm.promo_id,
  lm.promo_type,
  lm.promo_cd,
  lm.promo_dscnt_type,
  lm.promo_dscnt_amt,
  lm.coin_dscnt,
  lm.earn_coin,
  lm.crtd_by,
  lm.crtd_dttm,
  lm.updt_by,
  lm.updt_dttm,
  
  -- Order & transaction IDs
  lo.tranh_id,
  lo.trand_id,
  lv.inh_id,
  lv.ind_id,
  
  -- User columns
  e.user_type,
  e.mobile_phone,
  e.user_name,
  e.mobile_crtd_dttm,
  
  -- Party columns
  f.mob_no,
  f.dob,
  f.age,
  f.gndr,
  f.party_id,
  f.mem_sts,
  f.mem_crtd_dttm,
  f.mem_ref_code,
  f.nationality_id,
  
  -- Campaign columns
  i.promo_start_dttm AS campaign_promo_start_dttm,
  i.promo_end_dttm AS campaign_promo_end_dttm,
  i.promo_dscnt_amt AS campaigns_promo_dscnt_amt,
  i.promo_dscnt_type AS campaigns_promo_dscnt_type,
  i.promo_dscnt_type_nm AS campaigns_promo_dscnt_type_nm,
  i.max_dscnt_amt AS campaigns_max_dscnt_amt,
  
  -- ===== CALCULATED COLUMNS (Business Logic) =====
  
  -- สัดส่วนมูลค่าไอเท็มเทียบกับยอดรวมทั้งออเดอร์
  SAFE_DIVIDE(lm.order_amt, lm.total_amt) AS bi_percent_item_per_total,
  
-- ค้นหามูลค่าหน้าบัตร (Face Value) สำหรับ Fuel Card โดยการแกะเลขท้ายสุดจากชื่อสินค้า
  CASE
    WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') 
      THEN lm.order_amt
    ELSE COALESCE(
      SAFE_CAST(
        REGEXP_REPLACE(
          (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
          r'[^0-9]', ''
        ) AS NUMERIC
      ),
      lm.order_amt
    )
  END AS bi_item_amount_before_fee,
  
  -- ราคาขายต่อหน่วย
  SAFE_DIVIDE(lm.order_amt, lm.order_qty) AS bi_saleprice_per_unit,
  
  -- แบ่งกลุ่มภาษี (Vat vs Non-Vat) ตามประเภทสินค้า
  CASE
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Easy Pass') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Fuel Card') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Game top up') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'M-Pass') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'MRT') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Phone Top-up') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Starbuck Top-up') > 0 THEN 'Non-Vat'
    WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Voucher') > 0 THEN 'Non-Vat'
    ELSE 'Vat'
  END AS bi_vat_type,
  
  -- คำนวณค่าธรรมเนียม Fuel Card (ส่วนต่างราคาขาย - มูลค่าหน้าบัตร)
  CASE
    WHEN SAFE_DIVIDE(lm.order_amt, lm.order_qty) > 
      CASE
        WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
        ELSE COALESCE(
          SAFE_CAST(
            REGEXP_REPLACE(
              (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
              r'[^0-9]', ''
            ) AS NUMERIC
          ),
          lm.order_amt
        )
      END
    THEN (SAFE_DIVIDE(lm.order_amt, lm.order_qty) - 
      CASE
        WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
        ELSE COALESCE(
          SAFE_CAST(
            REGEXP_REPLACE(
              (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
              r'[^0-9]', ''
            ) AS NUMERIC
          ),
          lm.order_amt
        )
      END) * lm.order_qty
    ELSE 0
  END AS bi_fuelcard_fee,
  
  -- ถอด VAT 7% ออกจากค่าธรรมเนียม Fuel Card
  SAFE_DIVIDE(
    CASE
      WHEN SAFE_DIVIDE(lm.order_amt, lm.order_qty) > 
        CASE
          WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
          ELSE COALESCE(
            SAFE_CAST(
              REGEXP_REPLACE(
                (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
                r'[^0-9]', ''
              ) AS NUMERIC
            ),
            lm.order_amt
          )
        END
      THEN (SAFE_DIVIDE(lm.order_amt, lm.order_qty) - 
        CASE
          WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
          ELSE COALESCE(
            SAFE_CAST(
              REGEXP_REPLACE(
                (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
                r'[^0-9]', ''
              ) AS NUMERIC
            ),
            lm.order_amt
          )
        END) * lm.order_qty
      ELSE 0
    END,
    1.07
  ) AS bi_fuelcard_fee_ex_vat,
  
  -- คำนวณยอดเงินไอเท็มแบบถอด VAT (อ้างอิงตาม bi_vat_type)
  CASE
    WHEN CASE
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Easy Pass') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Fuel Card') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Game top up') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'M-Pass') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'MRT') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Phone Top-up') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Starbuck Top-up') > 0 THEN 'Non-Vat'
      WHEN STRPOS(IFNULL(c.product_sub_cat_nm_en, ''), 'Voucher') > 0 THEN 'Non-Vat'
      ELSE 'Vat'
    END = 'Non-Vat'
    THEN CASE
      WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
      ELSE COALESCE(
        SAFE_CAST(
          REGEXP_REPLACE(
            (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
            r'[^0-9]', ''
          ) AS NUMERIC
        ),
        lm.order_amt
      )
    END
    ELSE SAFE_DIVIDE(
      CASE
        WHEN NOT REGEXP_CONTAINS(IFNULL(c.product_sub_cat_nm_en, ''), r'(?i)Fuel Card') THEN lm.order_amt
        ELSE COALESCE(
          SAFE_CAST(
            REGEXP_REPLACE(
              (SELECT x FROM UNNEST(ARRAY_REVERSE(REGEXP_EXTRACT_ALL(IFNULL(b.product_name_th, ''), r'[0-9][0-9,\.]*'))) x LIMIT 1),
              r'[^0-9]', ''
            ) AS NUMERIC
          ),
          lm.order_amt
        )
      END,
      1.07
    )
  END AS bi_item_amt_before_fee_ex_vat,
  
  -- ตรวจสอบและควบคุมเพดานส่วนลดสูงสุด (Discount Ceiling Validation)
  CASE
    WHEN IFNULL(i.max_dscnt_amt, 0) = 0 
      THEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END
    WHEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END = 0 
      THEN 0
    WHEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END > i.max_dscnt_amt 
      THEN i.max_dscnt_amt
    ELSE CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END
  END AS bi_total_discount_validate,
  
  -- กระจายส่วนลดและยอดเหรียญสะสมลงระดับไอเท็มตามสัดส่วน
  SAFE_DIVIDE(lm.order_amt, lm.total_amt) * 
  CASE
    WHEN IFNULL(i.max_dscnt_amt, 0) = 0 
      THEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END
    WHEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END = 0 
      THEN 0
    WHEN CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END > i.max_dscnt_amt 
      THEN i.max_dscnt_amt
    ELSE CASE
        WHEN lm.promo_dscnt_type = 'Percent' THEN (SAFE_DIVIDE(lm.promo_dscnt_amt, 100) * lm.total_amt)
        WHEN lm.promo_type = 'SHIP' AND lm.promo_dscnt_type = 'Percent' AND lm.promo_dscnt_amt = 100 THEN lm.shop_fee_amt
        ELSE lm.promo_dscnt_amt
      END
  END AS bi_discount_per_item_amount_with_fee,
  -- Coin Burn per Item
  SAFE_DIVIDE(lm.order_amt, lm.total_amt) * lm.coin_dscnt AS bi_coin_burn_per_item,
  
  -- คำนวณค่าจัดส่งแบบถอด VAT
  SAFE_DIVIDE(lm.shop_fee_amt, 1.07) AS bi_shipping_fee_ex_vat
FROM latest_livingmart lm
INNER JOIN latest_order lo 
  ON lm.order_no = lo.order_no
LEFT JOIN latest_invoice lv 
  ON lm.order_no = lv.order_no 
  AND lo.trand_id = lv.trand_id
LEFT JOIN latest_product_price g 
  ON CAST(lm.product_price_id AS STRING) = CAST(g.product_price_id AS STRING)
LEFT JOIN latest_product b 
  ON g.product_id = b.product_id
LEFT JOIN latest_product_sub_cat c 
  ON b.product_sub_cat_id = c.product_sub_cat_id
LEFT JOIN latest_product_cat d 
  ON c.product_cat_id = d.product_cat_id
LEFT JOIN latest_mobile_user e 
  ON CAST(e.customer_id AS STRING) = CAST(lm.ref_cus_id AS STRING)
LEFT JOIN latest_party f 
  ON f.party_id = e.user_name
LEFT JOIN latest_campaign i 
  ON CAST(lm.promo_id AS STRING) = CAST(i.promo_id AS STRING);