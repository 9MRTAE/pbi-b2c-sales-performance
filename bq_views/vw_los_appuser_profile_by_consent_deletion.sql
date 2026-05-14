/* =================================================================================
   USER LIFECYCLE & MARKETING COMPLIANCE MART
   - วัตถุประสงค์: รวมข้อมูลโปรไฟล์สมาชิก สถานะการให้ความยินยอม และการลบบัญชี
   - ข้อกำหนด: รักษา Schema เดิม 100% และจัดการ Mapping เพศให้เป็นมาตรฐาน
   ================================================================================= */
-- 1. [App User Snapshot] ดึงข้อมูลทะเบียนผู้ใช้งานแอปรายล่าสุด
WITH latest_mobile_users AS (
    SELECT 
        dwh_crtd_dttm, dwh_updt_dttm, date_id, customer_id, unit_id,
        user_name, mobile_phone, user_type, crtd_dttm, crtd_by,
        updt_dttm, updt_by,
    FROM `your-gcp-project`.los.dim_mobile_user
    -- เลือก Snapshot ล่าสุดรายบุคคล
    QUALIFY ROW_NUMBER() OVER(PARTITION BY customer_id ORDER BY date_id DESC) = 1
),
-- 2. [Loyalty Persona] ดึงโปรไฟล์สมาชิกพร้อมแปลสถานะเพศ (Gender Mapping)
latest_parties AS (
    SELECT 
        dwh_updt_dttm, full_nm_th, full_nm_en, dob, age, mob_no,
        -- Logic พิเศษ: แปลงค่าเพศจากภาษาไทยเป็น English สำหรับงาน Analytics
        CASE
            WHEN gndr LIKE '%หญิง%' THEN 'Female'
            WHEN gndr LIKE '%ชาย%' THEN 'Male'
            WHEN gndr LIKE '%ไม่ระบุเพศ%' THEN 'Not Specific'
            ELSE gndr 
        END AS gndr,
        crtd_dttm, party_type_id, party_id, date_id, mem_sts,
        mem_crtd_dttm, mem_ref_code,
    FROM `your-gcp-project`.los.dim_party
    -- กรองเฉพาะ Resident (1) และ Guest (2)
    WHERE CAST(party_type_id AS STRING) IN ('1', '2')
    QUALIFY ROW_NUMBER() OVER(PARTITION BY party_id ORDER BY date_id DESC) = 1
),
-- 3. [Compliance Layer] กรองสถานะ Marketing Consent ที่ Active ล่าสุด
latest_user_consents AS (
    SELECT  
        date_id, uconsent_id, user_id, consent_id, consent_type,
        consent_sts, version_nm, uconsent_sts, crtd_dttm, crtd_by,
    FROM `your-gcp-project`.los.fact_userconsent
    -- เลือกเฉพาะ Marketing Consent (MC) ที่ยังมีสถานะ Active
    WHERE consent_type = 'MC' AND consent_sts = 'actived'
    QUALIFY ROW_NUMBER() OVER(PARTITION BY user_id ORDER BY date_id DESC) = 1
),
-- 4. [Lifecycle Layer] ติดตามรายการ "ลบบัญชี" เพื่อความปลอดภัยของข้อมูล
latest_auth_users AS (
    SELECT 
        date_id, auth_id, mobile_user_id, phone_number,
        is_deleted, rec_actv_flag, crtd_dttm, crtd_by,
        updt_dttm, updt_by,
    FROM `your-gcp-project`.los.fact_authuser
    -- กรองเฉพาะผู้ใช้งานที่กดลบบัญชีออกไปแล้ว
    WHERE CAST(is_deleted AS STRING) = '1'
    QUALIFY ROW_NUMBER() OVER(PARTITION BY mobile_user_id ORDER BY date_id DESC) = 1
)
/* =================================================================================
   5. [Final Selection] รวมข้อมูลเพื่อสร้างมุมมอง 360 องศาด้าน Compliance
   ================================================================================= */
SELECT 
    CAST(a.customer_id AS STRING) AS customer_id,
    a.user_name,
    CAST(a.mobile_phone AS STRING) AS mobile_phone,
    a.user_type,
    a.unit_id,
    a.crtd_dttm AS register_crtd_dttm, 
    a.updt_dttm AS register_updt_dttm,
    
    -- ข้อมูลจากฝั่ง Loyalty/Party
    b.full_nm_th, b.full_nm_en, b.dob, b.age, b.mob_no, b.gndr,
    b.party_id, b.mem_sts, b.mem_crtd_dttm, b.mem_ref_code,
    
    -- ข้อมูล Consent (ถ้าเป็น NULL คือยังไม่เคยให้ความยินยอม)
    c.consent_type,
    c.uconsent_sts,
    
    -- ข้อมูลสถานะการลบบัญชี (สำคัญมากสำหรับการ Suppress ข้อมูล)
    CAST(d.is_deleted AS STRING) AS deleted_flag,
    d.updt_dttm AS deleted_update_date
FROM latest_mobile_users a
-- เชื่อมโยงข้อมูลสมาชิก
LEFT JOIN latest_parties b ON b.party_id = a.user_name
-- เชื่อมโยงข้อมูลความยินยอม
LEFT JOIN latest_user_consents c ON CAST(a.customer_id AS STRING) = CAST(c.user_id AS STRING)
-- เชื่อมโยงสถานะการลบบัญชี (ผ่าน user_name ซึ่งเป็น mobile_user_id ในตาราง auth)
LEFT JOIN latest_auth_users d ON d.mobile_user_id = a.user_name;