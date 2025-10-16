-- Delete existing records for the model
DELETE FROM anbc-hcb-prod.cpl_ing_sim_mmt_aet_hcb_prod.master_model_table_v2 
WHERE model_id = '7849'; # Get new from Darshan

-- Insert new records into the master model table
INSERT INTO anbc-hcb-prod.cpl_ing_sim_mmt_aet_hcb_prod.master_model_table_v2 

-- Inner join current daily snap with HT from Group activation
WITH eligibility AS (
    SELECT 
        a.*, 
        a.indiv_id AS individual_id
    FROM anbc-hcb-prod.ca_nba_aetna_hcb_prod.medicare_eligible_population_2025_dly_snap a
    LEFT JOIN anbc-hcb-prod.cpl_cnsv_aet_hcb_prod.campaign_run_member_journey_step b
        ON a.indiv_id = b.individual_id
        AND b.campaign_id IN ('129.10', '129.12')
    WHERE a.group_type IN ('Individual', 'DSNP') AND 
        b.individual_id IS NULL
),

-- HHV eligibility data already excludes NPI and other factors
hhv_eligibility AS (
    SELECT * 
    FROM anbc-hcb-prod.ca_mdcr_hhv_share_hcb_prod.v_hhv_eligibility_table_2025
),

hedis AS (
    SELECT DISTINCT 
        individual_id,
        1 AS hedis_dia_a1c_elig_ind
    FROM anbc-hcb-prod.ca_mdcr_share_hcb_prod.v_mcr_hol_hedis_pred AS P
    WHERE P.run_date IN (
        SELECT MAX(run_date) 
        FROM anbc-hcb-prod.ca_mdcr_share_hcb_prod.v_mcr_hol_hedis_pred
    )
    AND P.branch = 'master'
    AND P.measure_id IN ('908086') -- HbA1C Test: CDC (Comprehensive Diabetes Care) Hemoglobin A1c (HbA1c) Testing
),

diab_final AS (
    SELECT 
        base.indiv_id, 
        CASE 
            WHEN IFNULL(hedis.hedis_dia_a1c_elig_ind, 0) = 1 THEN 1 
            ELSE 0 
        END AS diabetes_ind,
        CASE 
            WHEN IFNULL(hedis.hedis_dia_a1c_elig_ind, 0) = 1 THEN 1 
            ELSE 0 
        END AS diabetes_hedis_ind
    FROM eligibility base
    LEFT JOIN hedis 
    ON base.indiv_id = hedis.individual_id
),

MMT_final AS (
    SELECT 
        a.individual_id,
        a.cms_cntrct_no,
        a.medcr_pbp_id,
        a.nextgen_psuid,
        a.group_type,
        a.segment_status,
        b.diabetes_ind,
        a.ma_market_pdp_product,
        a.proxy_id,
        a.indiv_anlytcs_id,
        CASE 
            WHEN segment_status IN ("Group_Standard", "Group_AHR_Plus") AND diabetes_ind = 1 THEN "dia_elig_ind"
            ELSE "" 
        END AS dia_elig_ind,
        CASE 
            WHEN segment_status IN ('Group_Standard', 'Group_AHR_Plus', 'Group_Lite', 'Group_HHV', 'Group_HHV_Expansion', 'IVL_Standard', 'IVL_Allina', 'IVL_DSNP') THEN "hhv_elig_ind" 
            ELSE "" 
        END AS hhv_elig_ind,
        CASE 
            WHEN segment_status IN ('IVL_DSNP') THEN "hra_elig_ind" 
            ELSE ""  
        END AS hra_elig_ind,
        CASE 
            WHEN segment_status IN ('Group_Standard', 'Group_AHR_Plus', 'IVL_Standard', 'IVL_Allina', 'IVL_DSNP') THEN "awv_ape_elig_ind" 
            ELSE "" 
        END AS awv_ape_elig_ind,
        CASE 
            WHEN segment_status IN ('Group_Standard', 'Group_AHR_Plus', 'Group_Lite') THEN "ps_elig_ind" 
            ELSE "" 
        END AS ps_elig_ind,
        CASE 
            WHEN segment_status IN ('IVL_Standard', 'IVL_Allina', 'IVL_DSNP') THEN "colo_elig_ind" 
            ELSE "" 
        END AS colo_elig_ind,
        CASE 
            WHEN segment_status IN ('IVL_Standard', 'IVL_Allina', 'IVL_DSNP') THEN "opt_in_elig_ind" 
            ELSE "" 
        END AS opt_in_elig_ind,
        CASE 
            WHEN segment_status IN ('IVL_Standard', 'IVL_Allina', 'Group_Standard', 'Group_AHR_Plus', 'Group_Lite') THEN "all_vax_elig_ind" 
            ELSE "" 
        END AS all_vax_elig_ind,
        CASE 
            WHEN cms_cntrct_no = 'H4982' AND medcr_pbp_id IN ('008', '009', '016') THEN 1  
            ELSE 0 
        END AS ca_dsnp_ind,
        IF(uh.individual_id IS NULL, 0, 1) AS uh_ind,
        'FR' AS campaign_outreach
    FROM eligibility a 
    LEFT JOIN diab_final b
    ON a.individual_id = b.indiv_id
    LEFT JOIN (
        SELECT DISTINCT individual_id
        FROM anbc-hcb-prod.ca_mdcr_share_hcb_prod.v_medicare_universal_holdout
        WHERE yr = EXTRACT(YEAR FROM CURRENT_DATE)
        AND holdout_flg = 1
    ) AS uh 
    ON a.individual_id = uh.individual_id
    LEFT JOIN hhv_eligibility h
    ON a.individual_id = h.individual_id
    WHERE (uh.individual_id IS NULL)
),

MMT AS (
    SELECT DISTINCT 
        CONCAT(
            '{',
            '"member_id":"', IFNULL(p.indiv_anlytcs_id, ''), '",',
            '"contract_number":"', IFNULL(p.cms_cntrct_no, ''), '",',
            '"pbp":"', IFNULL(p.medcr_pbp_id, ''), '",',
            '"psuid":"', IFNULL(p.nextgen_psuid, ''), '",',
            '"group_type":"', IFNULL(p.group_type, ''), '",',
            '"segment_status":"', IFNULL(p.segment_status, ''), '",',
            '"ca_dsnp_ind":"', p.ca_dsnp_ind, '",',
            '"uh_ind":"', p.uh_ind, '",',
            '"diabetes_ind":"', p.diabetes_ind, '",',
            '"dia_elig_ind":"', p.dia_elig_ind, '",',
            '"hhv_elig_ind":"', p.hhv_elig_ind, '",',
            '"hra_elig_ind":"', p.hra_elig_ind, '",',
            '"awv_ape_elig_ind":"', p.awv_ape_elig_ind, '",',
            '"ps_elig_ind":"', p.ps_elig_ind, '",',
            '"colo_elig_ind":"', p.colo_elig_ind, '",',
            '"opt_in_elig_ind":"', p.opt_in_elig_ind, '",',
            '"all_vax_elig_ind":"', p.all_vax_elig_ind, '",',
            '"market":"', p.ma_market_pdp_product, '",',
            '"campaign_outreach":"', p.campaign_outreach, '"',
            '}'
        ) AS custom_atts,
        p.individual_id AS individual_id,
        CURRENT_TIMESTAMP AS run_datetime,
        NULL AS y_pred,
        NULL AS y_proba,
        p.proxy_id AS proxy_id,
        p.individual_id AS y_id,
        '' AS uuid,
        '' AS ext_src_nm,
        '' AS ext_src_uuid,
        '' AS oppty_id,
        '7849' AS model_id,
        CURRENT_DATE() AS run_date
    FROM MMT_final AS p
    INNER JOIN anbc-hcb-prod.cpl_cnsv_aet_hcb_prod.cpl_enrich_membership cpl 
    ON p.individual_id = cpl.individual_id
    JOIN (
        SELECT DISTINCT individual_id 
        FROM anbc-hcb-prod.cpl_cnsv_aet_hcb_prod.nba_analytics_exp_design 
        WHERE campaign_id IN ('129.2', '129.3', '129.4', '129.5', '129.6', '129.7', '129.8', '129.9')
    ) AS ah 
    ON p.individual_id = ah.individual_id
)
SELECT * 
FROM MMT;

-- Count records for validation
SELECT 
    COUNT(*) AS count, 
    COUNT(DISTINCT individual_id) AS dist_count 
FROM anbc-hcb-prod.cpl_ing_sim_mmt_aet_hcb_prod.master_model_table_v2 
WHERE model_id = '7849';

