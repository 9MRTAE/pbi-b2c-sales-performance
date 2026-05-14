/* =================================================================================
   URBANICE MOBILE USER PROFILE & DEMOGRAPHIC MART
   - วัตถุประสงค์: รวบรวมข้อมูลโปรไฟล์ล่าสุดของผู้ใช้งาน และคำนวณข้อมูลประชากรศาสตร์ (Demographic)
   - Logic สำคัญ: การทำ Deduplication เพื่อหาโปรไฟล์ล่าสุด, การ Mapping ข้อมูลเพศ และการคำนวณอายุ
   ================================================================================= */
with latest_urb_user as (
  -- 1. [Dimension Layer] ดึงข้อมูล Master Profile และปรับปรุงคุณภาพข้อมูลเบื้องต้น
  select
  dwh_updt_dttm,
  urb_user_id,
  fb_user_id,
  noti_id,
  firstname,
  lastname,
  birthdate,
  -- [Data Cleansing Logic]: ปรับค่าข้อมูลเพศ (Gender) ให้เป็นมาตรฐานเดียวกัน (Normalization)
  case 
    when gender like '%FEMALE%' then 'Female'
    when gender like '%MALE%' then 'Male'
    when gender like '%OTHER%' then 'Not Specific'
    else gender
  end as gender,
  email,
  verification,
  user_identify,
  identify_type,
  is_verified,
  identify_crtd_dttm,
  identify_updt_dttm,
  crtd_dttm,
  crtd_by,
  updt_dttm,
  updt_by,
  -- [Deduplication Logic]: ใช้ ROW_NUMBER เพื่อดึงข้อมูลโปรไฟล์เวอร์ชันล่าสุดของผู้ใช้ (urb_user_id) 
  -- โดยอิงจาก date_id ล่าสุด เพื่อป้องกันข้อมูลซ้ำซ้อน
  ROW_NUMBER() OVER (PARTITION BY urb_user_id ORDER BY date_id DESC) AS rownum
  from `your-gcp-project.los.dim_urbmobileuser`
  qualify rownum = 1
)
/* =================================================================================
   2. [Final Output] เพิ่มมิติการคำนวณอายุและวันที่สร้างบัญชี
   ================================================================================= */
select
a.*,
-- [Calculated Field]: คำนวณอายุ (bi_age) โดยลบปีปัจจุบันด้วยปีเกิดที่ตัดออกมาจากสตริง birthdate
EXTRACT(YEAR FROM CURRENT_DATE()) - SAFE_CAST(SUBSTR(a.birthdate, 1, 4) AS INT64) AS bi_age,
-- [Time Dimension]: แปลงข้อมูล crtd_dttm ให้เป็นรูปแบบวันที่ (DATE) เพื่อความสะดวกในการทำรายงาน
date(a.crtd_dttm) as crtd_date
from latest_urb_user as a