-- 1) How is assistance distributed across sectors? (obligations vs disbursements)
SELECT
    f.transaction_type_name,
    s.usg_category_name,
    s.usg_sector_name,
    SUM(f.current_amount) AS total_current_amount
FROM aid_ledger.fact_assistance_transaction f
JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
WHERE f.fiscal_year BETWEEN 2010 AND 2026
  AND f.transaction_type_name IN ('Obligations', 'Disbursements')
GROUP BY f.transaction_type_name, s.usg_category_name, s.usg_sector_name
ORDER BY f.transaction_type_name, total_current_amount DESC;

-- 2) Which agencies manage assistance in different sectors?
SELECT
    f.transaction_type_name,
    s.usg_sector_name,
    ma.managing_agency_acronym,
    ma.managing_agency_name,
    SUM(f.current_amount) AS total_current_amount
FROM aid_ledger.fact_assistance_transaction f
JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
JOIN aid_ledger.dim_managing_agency ma ON f.managing_agency_id = ma.managing_agency_id
WHERE f.fiscal_year BETWEEN 2010 AND 2026
  AND f.transaction_type_name IN ('Obligations', 'Disbursements')
GROUP BY f.transaction_type_name, s.usg_sector_name, ma.managing_agency_acronym, ma.managing_agency_name
ORDER BY f.transaction_type_name, s.usg_sector_name, total_current_amount DESC;

-- 3) How has sectoral funding composition changed over time?
WITH sector_year AS (
    SELECT
        f.transaction_type_name,
        f.fiscal_year,
        s.usg_sector_name,
        SUM(f.current_amount) AS sector_amount
    FROM aid_ledger.fact_assistance_transaction f
    JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
    WHERE f.fiscal_year BETWEEN 2010 AND 2026
      AND f.transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY f.transaction_type_name, f.fiscal_year, s.usg_sector_name
),
year_totals AS (
    SELECT
        transaction_type_name,
        fiscal_year,
        SUM(sector_amount) AS year_amount
    FROM sector_year
    GROUP BY transaction_type_name, fiscal_year
)
SELECT
    sy.transaction_type_name,
    sy.fiscal_year,
    sy.usg_sector_name,
    sy.sector_amount,
    yt.year_amount,
    sy.sector_amount / NULLIF(yt.year_amount, 0) AS sector_share
FROM sector_year sy
JOIN year_totals yt
    ON sy.transaction_type_name = yt.transaction_type_name
   AND sy.fiscal_year = yt.fiscal_year
ORDER BY sy.transaction_type_name, sy.fiscal_year, sector_share DESC;

-- 4) Which countries have distinctive funding compositions?
WITH country_sector AS (
    SELECT
        f.transaction_type_name,
        f.country_id,
        c.country_name,
        s.usg_sector_name,
        SUM(f.current_amount) AS amount
    FROM aid_ledger.fact_assistance_transaction f
    JOIN aid_ledger.dim_country c ON f.country_id = c.country_id
    JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
    WHERE f.fiscal_year BETWEEN 2024 AND 2026
      AND f.transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY f.transaction_type_name, f.country_id, c.country_name, s.usg_sector_name
),
country_totals AS (
    SELECT transaction_type_name, country_id, SUM(amount) AS country_total
    FROM country_sector
    GROUP BY transaction_type_name, country_id
),
global_sector AS (
    SELECT transaction_type_name, usg_sector_name, SUM(amount) AS global_sector_amount
    FROM country_sector
    GROUP BY transaction_type_name, usg_sector_name
),
global_totals AS (
    SELECT transaction_type_name, SUM(global_sector_amount) AS global_total
    FROM global_sector
    GROUP BY transaction_type_name
)
SELECT
    cs.transaction_type_name,
    cs.country_name,
    cs.usg_sector_name,
    cs.amount,
    cs.amount / NULLIF(ct.country_total, 0) AS country_sector_share,
    gs.global_sector_amount / NULLIF(gt.global_total, 0) AS global_sector_share,
    (cs.amount / NULLIF(ct.country_total, 0))
        / NULLIF(gs.global_sector_amount / NULLIF(gt.global_total, 0), 0) AS location_quotient
FROM country_sector cs
JOIN country_totals ct
    ON cs.transaction_type_name = ct.transaction_type_name
   AND cs.country_id = ct.country_id
JOIN global_sector gs
    ON cs.transaction_type_name = gs.transaction_type_name
   AND cs.usg_sector_name = gs.usg_sector_name
JOIN global_totals gt
    ON cs.transaction_type_name = gt.transaction_type_name
WHERE ct.country_total > 10000000
ORDER BY cs.transaction_type_name, location_quotient DESC;

-- 5) What changed in FY2025 and FY2026? (highlight FY2026 as partial reporting year)
WITH fy AS (
    SELECT
        f.transaction_type_name,
        s.usg_sector_name,
        f.fiscal_year,
        SUM(f.current_amount) AS amount
    FROM aid_ledger.fact_assistance_transaction f
    JOIN aid_ledger.dim_usg_sector s ON f.usg_sector_id = s.usg_sector_id
    WHERE f.fiscal_year IN (2025, 2026)
      AND f.transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY f.transaction_type_name, s.usg_sector_name, f.fiscal_year
)
SELECT
    base.transaction_type_name,
    base.usg_sector_name,
    SUM(CASE WHEN base.fiscal_year = 2025 THEN base.amount ELSE 0 END) AS amount_fy2025,
    SUM(CASE WHEN base.fiscal_year = 2026 THEN base.amount ELSE 0 END) AS amount_fy2026_partial,
    SUM(CASE WHEN base.fiscal_year = 2026 THEN base.amount ELSE 0 END)
        - SUM(CASE WHEN base.fiscal_year = 2025 THEN base.amount ELSE 0 END) AS absolute_change,
    (
        SUM(CASE WHEN base.fiscal_year = 2026 THEN base.amount ELSE 0 END)
        - SUM(CASE WHEN base.fiscal_year = 2025 THEN base.amount ELSE 0 END)
    ) / NULLIF(SUM(CASE WHEN base.fiscal_year = 2025 THEN base.amount ELSE 0 END), 0) AS pct_change
FROM fy base
GROUP BY base.transaction_type_name, base.usg_sector_name
ORDER BY base.transaction_type_name, ABS(
    SUM(CASE WHEN base.fiscal_year = 2026 THEN base.amount ELSE 0 END)
    - SUM(CASE WHEN base.fiscal_year = 2025 THEN base.amount ELSE 0 END)
) DESC;
