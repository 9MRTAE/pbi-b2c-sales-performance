/* =================================================================================
   INTEGRATED MASTER MART: LIVING MART & HOME SERVICES
   - วัตถุประสงค์: แปลงข้อมูล Sale Order เป็น Financial Data Mart พร้อมใช้
   ================================================================================= */
-- 1. [Snapshot Layer] ดึงข้อมูลหัวเอกสารล่าสุด และปรับ Timezone เป็น Bangkok
with latest_order_header_raw as (
select
a.dwh_crtd_dttm,
a.dwh_updt_dttm,
a.date_id,
a.order_id,
a.order_cd,
a.od_cust_id,
a.od_cust_nm,
a.order_status_nm,
a.ref_client_order,
a.ship_commit_dttm,
datetime(a.order_dttm, 'Asia/Bangkok') as order_dttm,
a.doc_ref,
a.pay_ref,
a.ref_inv_cust_id,
a.ref_inv_cust_nm,
a.ref_ship_cust_id,
a.ref_ship_cust_nm,
a.pricelist_nm,
a.order_amt_untaxed,
a.order_amt_taxed,
a.total_amt,
a.invoiced_amt,
a.invh_count,
a.invh_id,
a.invoice_status_nm,
a.order_amt_untaxed_undisc,
datetime(a.ship_expected_dttm, 'Asia/Bangkok') as ship_expected_dttm,
a.is_expired,
a.order_totalamt_untaxed,
a.tax_totalamt,
a.order_type_nm,
a.shipping_policy,
a.shipping_count,
a.shipping_status_nm,
datetime(a.effective_date, 'Asia/Bangkok') as effective_date,
a.cart_qty,
a.los_payment_status_nm,
a.los_is_expired,
a.los_remark,
a.los_urb_cust_id,
a.los_transfer_status,
datetime(a.los_paid_dttm, 'Asia/Bangkok') as los_paid_dttm,
a.los_payment_mthd,
a.rec_actv_flag,
datetime(a.crtd_dttm, 'Asia/Bangkok') as crtd_dttm,
a.crtd_by,
datetime(a.updt_dttm, 'Asia/Bangkok') as updt_dttm,
a.updt_by
from `your-gcp-project.los.fact_odsaleorder` as a
qualify ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY date_id DESC) = 1
),
-- 2. [Filter Layer] กรองเฉพาะ "คำสั่งขาย" ที่ออกใบแจ้งหนี้ (Invoiced) แล้ว
latest_order_header_filtered as (
select *
from latest_order_header_raw
WHERE order_type_nm = 'คำสั่งขาย' AND invoice_status_nm = 'invoiced'
),
-- 3. [Snapshot Layer] ดึงรายละเอียดสินค้าเฉพาะออเดอร์ที่ผ่านการกรองแล้ว
latest_order_detail as (
select
date_id,
orderd_id,
order_id,
product_id,
product_nm,
product_temp_id,
product_temp_nm,
product_unit_nm,
product_uni_qty,
unit_nm,
pricelist_item_id,
item_unit_price,
discount,
subtotal_amt,
item_tax_amt,
total_amt,
total_amt_disc_untaxed,
total_amt_disc_taxed,
shipping_qty_method,
shipping_qty,
invoced_qty,
qty_to_invoiced,
od_item_type,
is_delivery,
product_qty,
reward_id,
coupon_id,
product_temp_attr_id,
scheduled_dttm,
free_qty_today,
qty_available_today,
qty_to_deliver,
product_short_nm,
product_cd,
product_attr_nm,
shipping_fee,
sale_price,
remark,
store_nm,
urb_cust_id,
product_variant_id,
product_variant_name,
rec_actv_flag,
crtd_dttm,
crtd_by,
updt_dttm,
updt_by
from `your-gcp-project.los.fact_odsaleorderdetail`
WHERE order_id IN 
    (SELECT order_id 
    FROM latest_order_header_filtered) 
    qualify ROW_NUMBER() OVER (PARTITION BY order_id, orderd_id ORDER BY date_id DESC) = 1
),
-- 4. [Dimension Layer] เตรียมข้อมูล Master: Product, Template, และ Attributes
latest_product as (
select
date_id,
product_id,
variant_extra_price,
sale_price,
default_product_cd,
product_cd,
ref_product_desc,
is_active,
product_temp_id,
product_temp_desc,
barcode,
standard_price,
product_display_nm,
avg_cost_amt,
total_cost_amt,
base_unit_price,
base_unit_nm,
delivery_price_1,
variant_image,
variant_name,
variant_name_1,
is_published,
product_nm,
product_desc,
category_nm,
is_sale,
is_purchase,
unit_name,
product_variant_ids,
product_variant_id,
store_nm,
sales_price_hist,
cost_hist,
shop_list_1,
shipping_type,
shipping_cost,
rec_actv_flag,
crtd_dttm,
crtd_by,
updt_dttm,
updt_by
from `your-gcp-project.los.dim_odproduct`
qualify ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY date_id DESC) = 1
),
latest_product_template as (
select
product_temp_id,
product_nm,
category_id,
category_nm,
sale_price,
standard_price,
sale_price_per_unit,
store_nm,
date_id
from `your-gcp-project.los.fact_odproducttemplate`
qualify ROW_NUMBER() OVER (PARTITION BY product_temp_id ORDER BY date_id DESC) = 1
),
latest_product_template_attr as (
select
product_temp_id,
product_temp_attr_id,
attr_disp_nm,
attr_value_nm,
date_id
from
`your-gcp-project.los.fact_odproducttattribute`
qualify ROW_NUMBER() OVER (PARTITION BY product_temp_id, product_temp_attr_id ORDER BY date_id DESC) = 1
),
-- 5. [Shipping Layer] ดึงที่อยู่จัดส่ง และทำความสะอาดข้อมูลเบื้องต้น
latest_order_shipping AS (
  SELECT
    ref_orderh_cd,
    picking_status,
    picking_dttm,
    shipping_address,
    in_transit,
    REGEXP_REPLACE(shipping_address, r'\n', ',') AS shipping_address_clean
  FROM `your-gcp-project.los.fact_odshipping`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY pickh_id ORDER BY date_id DESC) = 1
),
-- 6. [Parsing Layer] แกะที่อยู่ก้อนเดียวออกมาเป็นส่วนๆ (บ้านเลขที่, ถนน, ตำบล, อำเภอ, รหัสไปรษณีย์)
parsed_order_shipping AS (
  SELECT
    ref_orderh_cd,
    picking_status,
    picking_dttm,
    shipping_address,
    in_transit,
    shipping_address_clean,
    SPLIT(shipping_address_clean, ',') AS shipping_parts,
    TRIM(SPLIT(shipping_address_clean, ',')[SAFE_OFFSET(0)]) AS shipping_address_no,
    TRIM(SPLIT(shipping_address_clean, ',')[SAFE_OFFSET(1)]) AS shipping_address_village,
    TRIM(SPLIT(shipping_address_clean, ',')[SAFE_OFFSET(2)]) AS shipping_address_street,
    TRIM(SPLIT(shipping_address_clean, ',')[SAFE_OFFSET(3)]) AS shipping_address_subdistrict,
    TRIM(SPLIT(shipping_address_clean, ',')[SAFE_OFFSET(4)]) AS shipping_address_district,
    REGEXP_EXTRACT(shipping_address_clean, r'(\d{5})') AS shipping_postcode,
    REGEXP_EXTRACT(shipping_address_clean, r',\s*([A-Za-z\s]+)\s+\d{5}') AS shipping_province,
    REGEXP_EXTRACT(shipping_address_clean, r',\s*([A-Za-z\s]+)$') AS shipping_country
  FROM latest_order_shipping
),
latest_user_profile as (
select
*
from
`your-gcp-project.los.dim_odcustomer`
qualify ROW_NUMBER() OVER (PARTITION BY od_cust_id,urb_cust_id ORDER BY date_id DESC) = 1
),
-- 7. [Join Layer] รวมข้อมูลทุกตารางเข้าด้วยกันเป็น Flat Table (Base Result)
base_result as (
select
f.shipping_address_no,
f.shipping_address_village,
f.shipping_address_street,
f.shipping_address_subdistrict,
f.shipping_address_district,
f.shipping_province,
f.picking_status, 
f.picking_dttm,
f.shipping_address,
a.*,
date(a.order_dttm) as order_date,
date(a.los_paid_dttm) as los_paid_date,
b.orderd_id as detail_orderd_id,
b.product_cd as detail_product_cd,
b.product_nm as detail_product_nm,
b.product_temp_id as detail_product_temp_id,
b.product_temp_nm as detail_product_temp_nm,
b.product_variant_name as detail_product_variant_name,
b.product_short_nm as detail_product_short_nm,
b.product_attr_nm as detail_product_attr_nm,
b.item_unit_price as detail_item_unit_price,
b.discount as detail_discount,
b.subtotal_amt as detail_subtotal_amt,
b.item_tax_amt as detail_item_tax_amt,
b.total_amt as detail_total_amt,
b.total_amt_disc_untaxed as detail_total_amt_disc_untaxed,
b.total_amt_disc_taxed as detail_total_amt_disc_taxed,
b.product_qty as detail_product_qty,
b.shipping_qty as detail_shipping_qty,
b.invoced_qty as detail_invoice_qty,
b.store_nm as detail_store_nm,
b.sale_price as detail_sale_price,
c.product_cd as pd_product_cd,
c.product_temp_id as pd_product_temp_id,
c.product_temp_desc as pd_product_temp_desc,
c.barcode as pd_barcode,
c.standard_price as pd_standard_price,
c.product_display_nm as pd_product_display_nm,
c.avg_cost_amt as pd_avg_cost_amt,
c.product_nm as pd_product_nm,
c.category_nm as pd_category_nm,
c.variant_image as pd_variant_image ,
c.variant_name as pd_variant_name,
c.variant_name_1 as pd_variant_image_1,
c.sale_price as pd_sale_price,
c.variant_extra_price as pd_variant_extra_price,
d.product_nm as pd_temp_product_nm,
d.category_id as pd_temp_category_id,
-- We alias this here to match M logic naming convention for splitting
d.category_nm as pd_temp_category_nm,
d.sale_price as pd_temp_sale_price,
d.standard_price as pd_temp_standard_price,
d.sale_price_per_unit as pd_temp_sale_price_per_unit,
d.store_nm as pd_temp_store_nm,
e.attr_disp_nm as pd_temp_attr_disp_nm,
e.attr_value_nm as pd_temp_value_nm
from
latest_order_header_filtered as a
left join latest_order_detail as b on
a.order_id = b.order_id
left join latest_product as c on
b.product_id = c.product_id
left join latest_product_template as d on
d.product_temp_id = b.product_temp_id
left join latest_product_template_attr as e on
b.product_temp_attr_id = e.product_temp_attr_id
left join parsed_order_shipping as f on a.order_cd = f.ref_orderh_cd
-- left join latest_user_profile as g on a.od_cust_id = g.od_cust_id
),
/* -------------------------------------------------------------------------
   PART 2: M LANGUAGE TRANSFORMATION (Converted to SQL)
   -------------------------------------------------------------------------
*/
-- 8. [M-Logic Step 1] แยกหมวดหมู่สินค้าที่คั่นด้วย ":" และ Join กับ B2C External View
transformed_step_1 as (
select
base.*,
-- Simulating M: Split Column by Delimiter ":"
SPLIT(base.pd_temp_category_nm, ':')[SAFE_OFFSET(0)] as pd_temp_cat_bu,
SPLIT(base.pd_temp_category_nm, ':')[SAFE_OFFSET(1)] as pd_temp_cat_cate,
SPLIT(base.pd_temp_category_nm, ':')[SAFE_OFFSET(2)] as pd_temp_cat_subcate,
SPLIT(base.pd_temp_category_nm, ':')[SAFE_OFFSET(3)] as pd_temp_cat_store,
-- External View Columns
los_cat.product_name_th as los_product_name_th,
los_cat.product_name_en as los_product_name_en,
los_cat.product_sub_cat_nm_th as los_product_sub_cat_nm_th,
los_cat.product_sub_cat_nm_en as los_product_sub_cat_nm_en
from base_result as base
left join `your-gcp-project.bi.vw_b2c_livingmart_categoryproduct` as los_cat
    on base.detail_product_cd = los_cat.product_cd
),
-- 9. [M-Logic Step 2-3] กำหนดชื่อสินค้าหลัก และแบ่งหมวดหมู่สินค้า (Sub-Cat) ตาม Keyword
transformed_step_2 as (
select
*,
-- [Added Conditional Column] "bi_product_nm"
    CASE
WHEN los_product_name_en IS NOT NULL THEN los_product_name_en
WHEN detail_product_nm = 'Shipping fee' THEN 'Shipping fee'
ELSE detail_product_nm
END as bi_product_nm
from transformed_step_1
),
transformed_step_3 as (
select
*,
-- [Added Conditional Column] "bi_product_sub_category"
-- Note: SQL CASE works top-to-bottom, matching M's if-else-if order.
    COALESCE(
      CASE
        WHEN lower(bi_product_nm)  LIKE '%ล้างแอร์%' THEN 'AC Cleaning'
        WHEN lower(bi_product_nm)  LIKE '%ac cleaning%' THEN 'AC Cleaning'
        WHEN lower(bi_product_nm)  LIKE '%ทำความสะอาด%' THEN 'Home Cleaning'
        WHEN lower(bi_product_nm) LIKE '%ac big cleaning%' THEN 'AC Cleaning'
        WHEN lower(bi_product_nm)  LIKE '%ตรวจห้อง%' THEN 'Building Inspection'
        WHEN lower(bi_product_nm) LIKE '%tapioca squid bites%' THEN 'Food and Beverage'
        WHEN lower(bi_product_nm)  LIKE '%shipping fee%' THEN 'Shipping Fee'
        WHEN lower(bi_product_nm)  LIKE '%test%' THEN 'Test'
        WHEN lower(bi_product_nm)  LIKE '%mineral Wwater%' THEN 'Drinking Water'
        WHEN lower(bi_product_nm)  LIKE '%drinking water%' THEN 'Drinking Water'
        WHEN lower(bi_product_nm)  LIKE '%mineral water%' THEN 'Drinking Water'
        WHEN lower(bi_product_nm)  LIKE '%fiji Water%' THEN 'Drinking Water'
WHEN lower(bi_product_nm)  LIKE '%น้ำดื่ม%' THEN 'Drinking Water'
WHEN lower(bi_product_nm) LIKE '%water%' THEN 'Drinking Water'
WHEN los_product_sub_cat_nm_en IS NOT NULL THEN los_product_sub_cat_nm_en
        WHEN pd_temp_cat_subcate IS NOT NULL THEN pd_temp_cat_subcate
        ELSE NULL
      END, 
    '') as bi_product_sub_category
from transformed_step_2
),
-- 10. [M-Logic Step 4] แบ่ง Business Unit และจัดกลุ่มประเภทภาษี (VAT vs Non-VAT)
transformed_step_4 as (
select
*,
-- [BusinessUnit]
    CASE
WHEN bi_product_sub_category LIKE '%AC Cleaning%' THEN 'Home Services'
WHEN bi_product_sub_category LIKE '%Home Cleaning%' THEN 'Home Services'
WHEN bi_product_sub_category LIKE '%Building Inspection%' THEN 'Home Services'
    WHEN bi_product_sub_category LIKE '%Whale Services%' THEN 'Home Services'
ELSE 'Living Mart'
END as bi_bu,
-- [VatType]
    CASE
WHEN bi_product_sub_category LIKE '%Easy Pass%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Fuel Card%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Game top up%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%M-Pass%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%MRT%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Phone Top-up%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Starbuck Top-up%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Voucher%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%top-up%' THEN 'Non-Vat'
WHEN bi_product_sub_category LIKE '%Top-up%' THEN 'Non-Vat'
WHEN bi_product_sub_category IS NULL OR bi_product_sub_category = '' THEN 'Vat'
ELSE 'Vat'
END as bi_vat_type
from transformed_step_3
),
-- 11. [M-Logic Step 5-6] เลือกราคาขาย และคำนวณต้นทุนต่อชิ้น (หัก Margin ตามประเภทบริการ)
transformed_step_5 as (
select
*,
-- [SalesUnitPrice] "bi_sales_price"
    COALESCE(
      NULLIF(detail_sale_price, 0),
      NULLIF(pd_sale_price, 0),
      NULLIF(pd_temp_sale_price, 0),
      detail_item_unit_price
    ) as bi_sales_price
from transformed_step_4
),
transformed_step_6 as (
select
*,
-- [CostperItem] "bi_cost_per_unit"
    CASE
WHEN pd_standard_price <> 0
AND pd_standard_price IS NOT NULL THEN pd_standard_price
WHEN pd_temp_standard_price <> 0
AND pd_temp_standard_price IS NOT NULL THEN pd_temp_standard_price
WHEN bi_product_sub_category LIKE '%MRT%' THEN bi_sales_price
WHEN bi_product_sub_category LIKE '%Top-up%' THEN bi_sales_price
WHEN bi_product_nm LIKE '%Shell Gift Card 5000%' THEN 5000
WHEN bi_product_nm LIKE '%AC Cleaning Service (Wall Mount) (2 เครื่อง 1,158.-)%' THEN bi_sales_price * (1-0.0496)
WHEN bi_product_nm LIKE '%AC Cleaning Service (Wall Mount) (1 เครื่อง 599.-)%' THEN bi_sales_price * (1-0.0858)
WHEN bi_product_nm LIKE '%AC Cleaning Service (Wall Mount) (1 เครื่อง 649.-)%' THEN bi_sales_price * (1-0.1765)
WHEN bi_product_nm LIKE '%AC Cleaning Service (Wall Mount) (2 เครื่อง 1,298.-)%' THEN bi_sales_price * (1-0.1765)
WHEN bi_product_nm LIKE '%ล้างแอร์โซนพระราม 9 , รัชดา ราคาพิเศษ 2 เครื่อง 900-%' THEN bi_sales_price * (1-0.1250)
WHEN bi_product_nm LIKE '%AC Cleaning Service (Wall Mount) (2 เครื่อง 1,498.-)%' THEN bi_sales_price * (1-0.3577)
/*Fix Cost per Unit as 13 May 2026*/
WHEN bi_product_nm LIKE '%Shell Gift Card 1000.-%' THEN 1000
WHEN bi_product_nm LIKE '%Easy Shades Curtain Size 90x180cm - White%' THEN 179.1
WHEN bi_product_nm LIKE '%Easy Shades Size 90x180cm (Grey)%' THEN 199
WHEN bi_product_nm LIKE '%Enrich Bath Mat Size 50x80cm - Brown Grey%' THEN 179.1
WHEN bi_product_nm LIKE '%HS01-WS-006 บริการตรวจห้องเพื่อซ่อมแซม (คอนโด 1 ห้องนอน)%' THEN 963
WHEN bi_product_nm LIKE '%HS01-WS-007 บริการตรวจห้องเพื่อเคลมประกัน (คอนโด 1 ห้องนอน)%' THEN 963
WHEN bi_product_nm LIKE '%Wall-mounted AC cleaning (1 เครื่อง 699.-)%' THEN 594.15
WHEN bi_product_nm LIKE '%Wall-mounted AC cleaning (2 เครื่อง 1,380)%' THEN 1173
WHEN bi_product_nm LIKE '%Wall-mounted AC cleaning (3 เครื่อง 2,040)%' THEN 1734
WHEN bi_product_nm LIKE '%Wall-mounted AC cleaning (4 เครื่อง 2,600)%' THEN 2210
WHEN bi_product_nm LIKE '%น้ำดื่มคริสตัลขนาด 600 ml.  ซื้อน้ำ 10 แพ็ก แถมฟรี 1 แพ็ก%' THEN 460
WHEN bi_product_nm LIKE '%น้ำดื่มตราช้าง PET 600 ml. ซื้อน้ำ 10 แพ็ก แถมฟรี 1 แพ็ก%' THEN 460
ELSE pd_avg_cost_amt
END as bi_cost_per_unit,
    CASE 
      when bi_product_sub_category LIKE '%Whale%' THEN 'Whale Services'
      else 'LivingOS'
    END as bi_provider_nm
from transformed_step_5
),
-- 12. [Calculation Layer] คำนวณต้นทุนรวม และแกะมูลค่าหน้าบัตร (Face Value) ของ Fuel Card
final_calculations as (
select
*,
-- [ItemCostAmount]
    SAFE_MULTIPLY(CAST(bi_cost_per_unit AS NUMERIC), CAST(detail_product_qty AS NUMERIC)) as bi_item_cost,
-- [ItemAmountExFee] (Logic: Extract number from string if Fuel Card)
    CASE
WHEN bi_product_sub_category LIKE '%Fuel Card%' THEN
        COALESCE(
          SAFE_CAST(
            REPLACE(
              REGEXP_EXTRACT(bi_product_nm, r'([0-9,]+)(?:[^0-9]*)$'),
            ',', '')
          AS FLOAT64),
          CAST(bi_sales_price AS FLOAT64) -- fallback
        )
ELSE CAST(bi_sales_price AS FLOAT64)
END as bi_sale_amount_exc_fee
from transformed_step_6
)
-- 13. [Output Selection] สรุปยอดขายแบบถอด VAT, ค่าธรรมเนียมบัตรน้ำมัน และต้นทุนพิเศษของ Whale Services
select
*,
-- [SaleItemAmountExFee]
  SAFE_MULTIPLY(CAST(bi_sale_amount_exc_fee AS NUMERIC), CAST(detail_product_qty AS NUMERIC)) as bi_sale_item_amount,
-- [Added Custom] "bi_sale_item_amount_ex_vat"
  CASE
WHEN IFNULL(bi_vat_type, '') = 'Non-Vat'
      THEN SAFE_MULTIPLY(CAST(bi_sale_amount_exc_fee AS NUMERIC), CAST(detail_product_qty AS NUMERIC))
ELSE SAFE_DIVIDE(
          SAFE_MULTIPLY(CAST(bi_sale_amount_exc_fee AS NUMERIC), CAST(detail_product_qty AS NUMERIC)),
          1.07
        )
END as bi_sale_item_amount_ex_vat,
-- [FuelCardFee] "bi_fuelcard_fee"
  CASE
WHEN CAST(bi_sales_price AS NUMERIC) > CAST(bi_sale_amount_exc_fee AS NUMERIC)
      THEN SAFE_MULTIPLY(
            CAST(bi_sales_price AS NUMERIC) - CAST(bi_sale_amount_exc_fee AS NUMERIC),
            CAST(detail_product_qty AS NUMERIC)
          )
ELSE 0
END as bi_fuelcard_fee,
-- [Added Custom1] "bi_fuelcard_fee_ex_vat"
  CASE
WHEN CAST(bi_sales_price AS NUMERIC) > CAST(bi_sale_amount_exc_fee AS NUMERIC)
      THEN SAFE_DIVIDE(
            SAFE_MULTIPLY(
              CAST(bi_sales_price AS NUMERIC) - CAST(bi_sale_amount_exc_fee AS NUMERIC),
              CAST(detail_product_qty AS NUMERIC)
            ),
            1.07
          )
ELSE 0
END as bi_fuelcard_fee_ex_vat,
  /* -------------------------------------------------------------------------
     MERGE FROM M: bi_item_cost_amount + bi_item_cost_amount_ex_vat (handle error)
     -------------------------------------------------------------------------
  */
  -- Whale Services Logic: คิดต้นทุนที่ 85% ของราคาขาย (Commission 15%)
  CASE
    WHEN IFNULL(bi_provider_nm, '') = 'Whale Services'
      THEN SAFE_MULTIPLY(
            SAFE_MULTIPLY(CAST(bi_sales_price AS NUMERIC), CAST(detail_product_qty AS NUMERIC)),
            0.85
          )
    ELSE CAST(bi_item_cost AS NUMERIC)
  END AS bi_item_cost_amount,
  -- M: if [bi_vat_type] = "Non-Vat" then [bi_item_cost_amount] else [bi_item_cost_amount]/1.07
-- คำนวณต้นทุนแบบถอด VAT (Ex-VAT)
  CASE
    WHEN IFNULL(bi_vat_type, '') = 'Non-Vat'
      THEN
        CASE
          WHEN IFNULL(bi_provider_nm, '') = 'Whale Services'
            THEN SAFE_MULTIPLY(
                  SAFE_MULTIPLY(CAST(bi_sales_price AS NUMERIC), CAST(detail_product_qty AS NUMERIC)),
                  0.85
                )
          ELSE CAST(bi_item_cost AS NUMERIC)
        END
    ELSE SAFE_DIVIDE(
        CASE
          WHEN IFNULL(bi_provider_nm, '') = 'Whale Services'
            THEN SAFE_MULTIPLY(
                  SAFE_MULTIPLY(CAST(bi_sales_price AS NUMERIC), CAST(detail_product_qty AS NUMERIC)),
                  0.85
                )
          ELSE CAST(bi_item_cost AS NUMERIC)
        END,
        1.07
      )
  END AS bi_item_cost_amount_ex_vat
from final_calculations;