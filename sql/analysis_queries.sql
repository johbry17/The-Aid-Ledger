/*
The Aid Ledger analytical query pack
-----------------------------------
Core framing:
  - Historical baseline: FY2010-FY2024
  - Immediate sequence: FY2024-FY2026 (FY2026 is partial/preliminary)
All queries keep Obligations and Disbursements distinct.
*/

-- -----------------------------------------------------------------------------
-- 0) Shared base CTE for ad-hoc reuse (copy into downstream queries as needed)
-- -----------------------------------------------------------------------------
WITH base AS (
    SELECT
        f.fiscal_year,
        f.transaction_type_name,
        f.current_amount,
        f.country_id,
        c.country_name,
        c.region_name,
        f.usg_sector_id,
        s.usg_sector_name,
        s.usg_category_name,
        f.funding_agency_id,
        fa.funding_agency_acronym,
        fa.funding_agency_name,
        f.managing_agency_id,
        ma.managing_agency_acronym,
        ma.managing_agency_name,
        CASE
            WHEN f.fiscal_year BETWEEN 2010 AND 2024 THEN 'baseline_2010_2024'
            WHEN f.fiscal_year = 2025 THEN 'fy2025_transition'
            WHEN f.fiscal_year = 2026 THEN 'fy2026_partial'
            ELSE 'outside_scope'
        END AS period_label
    FROM aid_ledger.fact_assistance_transaction f
    LEFT JOIN aid_ledger.dim_country c ON f.country_id = c.country_id
    LEFT JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
    LEFT JOIN aid_ledger.dim_funding_agency fa ON f.funding_agency_id = fa.funding_agency_id
    LEFT JOIN aid_ledger.dim_managing_agency ma ON f.managing_agency_id = ma.managing_agency_id
    WHERE f.transaction_type_name IN ('Obligations', 'Disbursements')
      AND f.fiscal_year BETWEEN 2010 AND 2026
)
SELECT * FROM base LIMIT 0;

-- -----------------------------------------------------------------------------
-- 1) Portfolio scale and annual trend context (FY2010-FY2026)
-- -----------------------------------------------------------------------------
SELECT
    fiscal_year,
    transaction_type_name,
    SUM(current_amount) AS amount_usd
FROM aid_ledger.fact_assistance_transaction
WHERE transaction_type_name IN ('Obligations', 'Disbursements')
  AND fiscal_year BETWEEN 2010 AND 2026
GROUP BY fiscal_year, transaction_type_name
ORDER BY fiscal_year, transaction_type_name;

-- -----------------------------------------------------------------------------
-- 2) Historical baseline sector composition (FY2010-FY2024)
--    Includes pooled totals/shares and average annual totals/shares.
-- -----------------------------------------------------------------------------
WITH sector_year AS (
    SELECT
        transaction_type_name,
        fiscal_year,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year BETWEEN 2010 AND 2024
    GROUP BY transaction_type_name, fiscal_year, usg_sector_id
),
sector_year_with_share AS (
    SELECT
        sy.transaction_type_name,
        sy.fiscal_year,
        sy.usg_sector_id,
        sy.amount_usd,
        sy.amount_usd
          / NULLIF(SUM(sy.amount_usd) OVER (PARTITION BY sy.transaction_type_name, sy.fiscal_year), 0) AS annual_share
    FROM sector_year sy
),
sector_pooled AS (
    SELECT
        transaction_type_name,
        usg_sector_id,
        SUM(amount_usd) AS pooled_amount_usd,
        AVG(amount_usd) AS avg_annual_amount_usd
    FROM sector_year
    GROUP BY transaction_type_name, usg_sector_id
),
sector_avg_share AS (
    SELECT
        transaction_type_name,
        usg_sector_id,
        AVG(annual_share) AS avg_annual_share
    FROM sector_year_with_share
    GROUP BY transaction_type_name, usg_sector_id
),
totals AS (
    SELECT
        transaction_type_name,
        SUM(pooled_amount_usd) AS pooled_total_usd,
        SUM(avg_annual_amount_usd) AS avg_annual_total_usd
    FROM sector_pooled
    GROUP BY transaction_type_name
)
SELECT
    sp.transaction_type_name,
    s.usg_category_name,
    s.usg_sector_name,
    sp.pooled_amount_usd,
    sp.pooled_amount_usd / NULLIF(t.pooled_total_usd, 0) AS pooled_share,
    sp.avg_annual_amount_usd,
    sas.avg_annual_share
FROM sector_pooled sp
JOIN sector_avg_share sas
  ON sp.transaction_type_name = sas.transaction_type_name
 AND sp.usg_sector_id = sas.usg_sector_id
JOIN totals t USING (transaction_type_name)
JOIN aid_ledger.dim_usg_sector s ON sp.usg_sector_id = s.usg_sector_id
ORDER BY sp.transaction_type_name, pooled_share DESC;

-- -----------------------------------------------------------------------------
-- 3) Immediate sector sequence (FY2024-FY2026): amounts, shares, changes
-- -----------------------------------------------------------------------------
WITH seq AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year IN (2024, 2025, 2026)
    GROUP BY fiscal_year, transaction_type_name, usg_sector_id
),
year_totals AS (
    SELECT fiscal_year, transaction_type_name, SUM(amount_usd) AS year_total_usd
    FROM seq
    GROUP BY fiscal_year, transaction_type_name
),
with_shares AS (
    SELECT
        s.fiscal_year,
        s.transaction_type_name,
        s.usg_sector_id,
        s.amount_usd,
        s.amount_usd / NULLIF(yt.year_total_usd, 0) AS share
    FROM seq s
    JOIN year_totals yt
      ON s.fiscal_year = yt.fiscal_year
     AND s.transaction_type_name = yt.transaction_type_name
)
SELECT
    ws.transaction_type_name,
    d.usg_category_name,
    d.usg_sector_name,
    SUM(CASE WHEN ws.fiscal_year = 2024 THEN ws.amount_usd ELSE 0 END) AS amount_fy2024,
    SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.amount_usd ELSE 0 END) AS amount_fy2025,
    SUM(CASE WHEN ws.fiscal_year = 2026 THEN ws.amount_usd ELSE 0 END) AS amount_fy2026_partial,
    SUM(CASE WHEN ws.fiscal_year = 2026 THEN ws.amount_usd ELSE 0 END)
      - SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.amount_usd ELSE 0 END) AS abs_diff_2026_vs_2025,
    (
        SUM(CASE WHEN ws.fiscal_year = 2026 THEN ws.amount_usd ELSE 0 END)
      - SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.amount_usd ELSE 0 END)
    ) / NULLIF(SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.amount_usd ELSE 0 END), 0) AS pct_diff_2026_vs_2025,
    SUM(CASE WHEN ws.fiscal_year = 2024 THEN ws.share ELSE 0 END) AS share_fy2024,
    SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.share ELSE 0 END) AS share_fy2025,
    SUM(CASE WHEN ws.fiscal_year = 2026 THEN ws.share ELSE 0 END) AS share_fy2026_partial,
    (
        SUM(CASE WHEN ws.fiscal_year = 2026 THEN ws.share ELSE 0 END)
      - SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.share ELSE 0 END)
    ) AS pp_diff_2026_vs_2025,
    (
        SUM(CASE WHEN ws.fiscal_year = 2025 THEN ws.share ELSE 0 END)
      - SUM(CASE WHEN ws.fiscal_year = 2024 THEN ws.share ELSE 0 END)
    ) AS pp_diff_2025_vs_2024
FROM with_shares ws
JOIN aid_ledger.dim_usg_sector d ON ws.usg_sector_id = d.usg_sector_id
GROUP BY ws.transaction_type_name, d.usg_category_name, d.usg_sector_name
ORDER BY ws.transaction_type_name, ABS(pp_diff_2026_vs_2025) DESC;

-- -----------------------------------------------------------------------------
-- 4) Historical funding-agency and managing-agency roles (FY2010-FY2024)
-- -----------------------------------------------------------------------------
WITH hist_funding AS (
    SELECT
        transaction_type_name,
        funding_agency_id,
        SUM(current_amount) AS pooled_amount_usd,
        SUM(current_amount) / 15.0 AS avg_annual_amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year BETWEEN 2010 AND 2024
    GROUP BY transaction_type_name, funding_agency_id
),
funding_totals AS (
    SELECT transaction_type_name, SUM(pooled_amount_usd) AS pooled_total_usd
    FROM hist_funding
    GROUP BY transaction_type_name
)
SELECT
    hf.transaction_type_name,
    fa.funding_agency_acronym,
    fa.funding_agency_name,
    hf.pooled_amount_usd,
    hf.pooled_amount_usd / NULLIF(ft.pooled_total_usd, 0) AS pooled_share,
    hf.avg_annual_amount_usd
FROM hist_funding hf
JOIN funding_totals ft USING (transaction_type_name)
JOIN aid_ledger.dim_funding_agency fa ON hf.funding_agency_id = fa.funding_agency_id
ORDER BY hf.transaction_type_name, pooled_share DESC;

WITH hist_managing AS (
    SELECT
        transaction_type_name,
        managing_agency_id,
        SUM(current_amount) AS pooled_amount_usd,
        SUM(current_amount) / 15.0 AS avg_annual_amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year BETWEEN 2010 AND 2024
    GROUP BY transaction_type_name, managing_agency_id
),
managing_totals AS (
    SELECT transaction_type_name, SUM(pooled_amount_usd) AS pooled_total_usd
    FROM hist_managing
    GROUP BY transaction_type_name
)
SELECT
    hm.transaction_type_name,
    ma.managing_agency_acronym,
    ma.managing_agency_name,
    hm.pooled_amount_usd,
    hm.pooled_amount_usd / NULLIF(mt.pooled_total_usd, 0) AS pooled_share,
    hm.avg_annual_amount_usd
FROM hist_managing hm
JOIN managing_totals mt USING (transaction_type_name)
JOIN aid_ledger.dim_managing_agency ma ON hm.managing_agency_id = ma.managing_agency_id
ORDER BY hm.transaction_type_name, pooled_share DESC;

-- -----------------------------------------------------------------------------
-- 5) Immediate agency sequence (FY2024-FY2026), obligations focus
-- -----------------------------------------------------------------------------
WITH funding_seq AS (
    SELECT
        fiscal_year,
        funding_agency_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year IN (2024, 2025, 2026)
    GROUP BY fiscal_year, funding_agency_id
),
funding_totals AS (
    SELECT fiscal_year, SUM(amount_usd) AS total_usd
    FROM funding_seq
    GROUP BY fiscal_year
)
SELECT
    fs.fiscal_year,
    fa.funding_agency_acronym,
    fa.funding_agency_name,
    fs.amount_usd,
    fs.amount_usd / NULLIF(ft.total_usd, 0) AS share
FROM funding_seq fs
JOIN funding_totals ft USING (fiscal_year)
JOIN aid_ledger.dim_funding_agency fa ON fs.funding_agency_id = fa.funding_agency_id
ORDER BY fs.fiscal_year, share DESC;

WITH managing_seq AS (
    SELECT
        fiscal_year,
        managing_agency_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year IN (2024, 2025, 2026)
    GROUP BY fiscal_year, managing_agency_id
),
managing_totals AS (
    SELECT fiscal_year, SUM(amount_usd) AS total_usd
    FROM managing_seq
    GROUP BY fiscal_year
)
SELECT
    ms.fiscal_year,
    ma.managing_agency_acronym,
    ma.managing_agency_name,
    ms.amount_usd,
    ms.amount_usd / NULLIF(mt.total_usd, 0) AS share
FROM managing_seq ms
JOIN managing_totals mt USING (fiscal_year)
JOIN aid_ledger.dim_managing_agency ma ON ms.managing_agency_id = ma.managing_agency_id
ORDER BY ms.fiscal_year, share DESC;

-- -----------------------------------------------------------------------------
-- 6) Agency-sector structure, baseline vs immediate sequence (obligations)
-- -----------------------------------------------------------------------------
WITH agency_sector AS (
    SELECT
        CASE
            WHEN fiscal_year BETWEEN 2010 AND 2024 THEN 'baseline_2010_2024'
            WHEN fiscal_year = 2024 THEN 'fy2024'
            WHEN fiscal_year = 2025 THEN 'fy2025'
            WHEN fiscal_year = 2026 THEN 'fy2026_partial'
        END AS period_label,
        funding_agency_id,
        managing_agency_id,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year BETWEEN 2010 AND 2026
    GROUP BY 1, funding_agency_id, managing_agency_id, usg_sector_id
)
SELECT
    a.period_label,
    fa.funding_agency_acronym,
    ma.managing_agency_acronym,
    s.usg_sector_name,
    a.amount_usd
FROM agency_sector a
LEFT JOIN aid_ledger.dim_funding_agency fa ON a.funding_agency_id = fa.funding_agency_id
LEFT JOIN aid_ledger.dim_managing_agency ma ON a.managing_agency_id = ma.managing_agency_id
LEFT JOIN aid_ledger.dim_usg_sector s ON a.usg_sector_id = s.usg_sector_id
WHERE a.period_label IS NOT NULL
ORDER BY a.period_label, a.amount_usd DESC;

-- -----------------------------------------------------------------------------
-- 7) Country-attributed vs total portfolio coverage by year and type
-- -----------------------------------------------------------------------------
SELECT
    fiscal_year,
    transaction_type_name,
    SUM(current_amount) AS total_amount_usd,
    SUM(CASE WHEN country_id IS NOT NULL THEN current_amount ELSE 0 END) AS country_attributed_amount_usd,
    SUM(CASE WHEN country_id IS NULL THEN current_amount ELSE 0 END) AS unattributed_amount_usd,
    SUM(CASE WHEN country_id IS NOT NULL THEN current_amount ELSE 0 END)
      / NULLIF(SUM(current_amount), 0) AS country_attributed_share
FROM aid_ledger.fact_assistance_transaction
WHERE transaction_type_name IN ('Obligations', 'Disbursements')
  AND fiscal_year BETWEEN 2010 AND 2026
GROUP BY fiscal_year, transaction_type_name
ORDER BY fiscal_year, transaction_type_name;

-- -----------------------------------------------------------------------------
-- 8) Country-sector specialization (location quotient), baseline lens
--    Uses baseline obligations, with minimum country threshold.
-- -----------------------------------------------------------------------------
WITH country_sector AS (
    SELECT
        country_id,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year BETWEEN 2010 AND 2024
      AND country_id IS NOT NULL
    GROUP BY country_id, usg_sector_id
),
country_totals AS (
    SELECT country_id, SUM(amount_usd) AS country_total_usd
    FROM country_sector
    GROUP BY country_id
),
eligible_countries AS (
    SELECT country_id
    FROM country_totals
    WHERE country_total_usd >= 1000000000
),
country_sector_filtered AS (
    SELECT cs.*
    FROM country_sector cs
    JOIN eligible_countries ec USING (country_id)
),
global_sector AS (
    SELECT usg_sector_id, SUM(amount_usd) AS global_sector_usd
    FROM country_sector_filtered
    GROUP BY usg_sector_id
),
global_total AS (
    SELECT SUM(global_sector_usd) AS global_total_usd
    FROM global_sector
)
SELECT
    c.country_name,
    s.usg_sector_name,
    csf.amount_usd,
    csf.amount_usd / NULLIF(ct.country_total_usd, 0) AS country_sector_share,
    gs.global_sector_usd / NULLIF(gt.global_total_usd, 0) AS global_sector_share,
    (csf.amount_usd / NULLIF(ct.country_total_usd, 0))
      / NULLIF(gs.global_sector_usd / NULLIF(gt.global_total_usd, 0), 0) AS location_quotient
FROM country_sector_filtered csf
JOIN country_totals ct USING (country_id)
JOIN aid_ledger.dim_country c USING (country_id)
JOIN global_sector gs USING (usg_sector_id)
JOIN aid_ledger.dim_usg_sector s USING (usg_sector_id)
CROSS JOIN global_total gt
ORDER BY location_quotient DESC;

-- -----------------------------------------------------------------------------
-- 9) Country-sector specialization, immediate sequence lens (FY2024-2026)
-- -----------------------------------------------------------------------------
WITH country_sector AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        country_id,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year IN (2024, 2025, 2026)
      AND country_id IS NOT NULL
    GROUP BY fiscal_year, transaction_type_name, country_id, usg_sector_id
),
country_totals AS (
    SELECT fiscal_year, transaction_type_name, country_id, SUM(amount_usd) AS country_total_usd
    FROM country_sector
    GROUP BY fiscal_year, transaction_type_name, country_id
),
eligible_countries AS (
    SELECT fiscal_year, transaction_type_name, country_id
    FROM country_totals
    WHERE country_total_usd >= 100000000
),
filtered AS (
    SELECT cs.*
    FROM country_sector cs
    JOIN eligible_countries ec
      ON cs.fiscal_year = ec.fiscal_year
     AND cs.transaction_type_name = ec.transaction_type_name
     AND cs.country_id = ec.country_id
),
global_sector AS (
    SELECT fiscal_year, transaction_type_name, usg_sector_id, SUM(amount_usd) AS global_sector_usd
    FROM filtered
    GROUP BY fiscal_year, transaction_type_name, usg_sector_id
),
global_totals AS (
    SELECT fiscal_year, transaction_type_name, SUM(global_sector_usd) AS global_total_usd
    FROM global_sector
    GROUP BY fiscal_year, transaction_type_name
)
SELECT
    f.fiscal_year,
    c.country_name,
    s.usg_sector_name,
    f.amount_usd,
    f.amount_usd / NULLIF(ct.country_total_usd, 0) AS country_sector_share,
    gs.global_sector_usd / NULLIF(gt.global_total_usd, 0) AS global_sector_share,
    (f.amount_usd / NULLIF(ct.country_total_usd, 0))
      / NULLIF(gs.global_sector_usd / NULLIF(gt.global_total_usd, 0), 0) AS location_quotient
FROM filtered f
JOIN country_totals ct
  ON f.fiscal_year = ct.fiscal_year
 AND f.transaction_type_name = ct.transaction_type_name
 AND f.country_id = ct.country_id
JOIN global_sector gs
  ON f.fiscal_year = gs.fiscal_year
 AND f.transaction_type_name = gs.transaction_type_name
 AND f.usg_sector_id = gs.usg_sector_id
JOIN global_totals gt
  ON f.fiscal_year = gt.fiscal_year
 AND f.transaction_type_name = gt.transaction_type_name
JOIN aid_ledger.dim_country c ON f.country_id = c.country_id
JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
ORDER BY f.fiscal_year, location_quotient DESC;

-- -----------------------------------------------------------------------------
-- 10) FY2026 reconciliation discrepancy (official by-country vs loaded totals)
-- -----------------------------------------------------------------------------
WITH loaded AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        SUM(current_amount) AS loaded_amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE fiscal_year = 2026
      AND transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY fiscal_year, transaction_type_name
),
official AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        SUM(official_amount) AS official_amount_usd
    FROM aid_ledger.reconciliation_api_totals
    WHERE fiscal_year = 2026
      AND transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY fiscal_year, transaction_type_name
)
SELECT
    l.fiscal_year,
    l.transaction_type_name,
    l.loaded_amount_usd,
    o.official_amount_usd,
    l.loaded_amount_usd - o.official_amount_usd AS absolute_diff_usd,
    (l.loaded_amount_usd - o.official_amount_usd) / NULLIF(o.official_amount_usd, 0) AS relative_diff
FROM loaded l
JOIN official o
  ON l.fiscal_year = o.fiscal_year
 AND l.transaction_type_name = o.transaction_type_name
ORDER BY l.transaction_type_name;
