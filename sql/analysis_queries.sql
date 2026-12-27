/*
=============================================================================
The Aid Ledger — Analytical Query Library
=============================================================================

Purpose
-------
This file is a reference library for the analytical queries that underpin
the Aid Ledger publication. It documents query intent, denominator choices,
and design decisions for future contributors and reproducibility review.

This file is NOT executed by the ETL pipeline or the Quarto report. The
report runs equivalent inline queries against the same PostgreSQL schema
(aid_ledger.*). Treat this file as the canonical record of analytical logic;
consult it when auditing report results or extending the analysis.

Analytical framing
------------------
  - Historical baseline:  FY2010–FY2024 (fifteen full fiscal years)
  - Immediate sequence:   FY2024, FY2025, FY2026 (overlapping; FY2024 is the
                          bridge year that appears in both lenses)
  - FY2026 status:        Partial/preliminary recording as of the extraction
                          date. All FY2026 figures should be labelled as
                          recorded preliminary amounts.

Denominators
------------
  - Sector shares:  sum of all transactions (not just classified ones) in the
                    given period and transaction type. Sectors with no
                    classification contribute to the denominator but not
                    to any sector's numerator.
  - Agency shares:  sum of all transactions for the year/type. The displayed
                    top-N agencies do NOT necessarily sum to 100%.
  - Country shares: sum of individual recipient countries only. World and
                    regional aggregate entries (country_id >= 1000 in source data)
                    are excluded from both numerator and denominator of country-share
                    calculations.
  - Location quotient global denominator: all individual-country transactions
                    before any display threshold, so the reference basket is
                    consistent across all recipient countries.

Transaction types
-----------------
Obligations and Disbursements are kept distinct in every query. Never sum
or average them together unless the intent is explicitly to pool them.

Known bugs corrected in this version
--------------------------------------
  - Query 8: `country_sector_filtered` CTE reference was undefined; corrected
             to `country_sector` (the unfiltered baseline of country-attributed
             obligations). The global denominator must include all countries,
             not only the threshold-eligible ones, so the location quotient
             measures concentration against the full activity basket.
  - Queries 6 & 12: `WHEN fiscal_year = 2024 THEN 'fy2024'` was unreachable
             because the preceding `BETWEEN 2010 AND 2024` condition always
             matched first. The dead branch has been removed. FY2024 belongs
             to the `baseline_2010_2024` period in these queries; for
             standalone FY2024 comparison, use the immediate-sequence queries
             (3, 5, 9, 13) which filter on `fiscal_year IN (2024, 2025, 2026)`.
=============================================================================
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
-- 2) Historical baseline sector composition (FY2010-FY2024), zero-year aware.
--    Average annual measures include all 15 years, including zero-activity years.
-- -----------------------------------------------------------------------------
WITH years AS (
    SELECT generate_series(2010, 2024) AS fiscal_year
),
types AS (
    SELECT unnest(ARRAY['Obligations', 'Disbursements']) AS transaction_type_name
),
sectors AS (
    SELECT usg_sector_id, usg_sector_name, usg_category_name
    FROM aid_ledger.dim_usg_sector
),
grid AS (
    SELECT
        y.fiscal_year,
        t.transaction_type_name,
        s.usg_sector_id,
        s.usg_sector_name,
        s.usg_category_name
    FROM years y
    CROSS JOIN types t
    CROSS JOIN sectors s
),
amounts AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        usg_sector_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE fiscal_year BETWEEN 2010 AND 2024
      AND transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY fiscal_year, transaction_type_name, usg_sector_id
),
year_totals AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        SUM(current_amount) AS year_total_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE fiscal_year BETWEEN 2010 AND 2024
      AND transaction_type_name IN ('Obligations', 'Disbursements')
    GROUP BY fiscal_year, transaction_type_name
),
merged AS (
    SELECT
        g.transaction_type_name,
        g.usg_sector_id,
        g.usg_sector_name,
        g.usg_category_name,
        g.fiscal_year,
        COALESCE(a.amount_usd, 0) AS amount_usd,
        COALESCE(a.amount_usd, 0) / NULLIF(yt.year_total_usd, 0) AS annual_share
    FROM grid g
    LEFT JOIN amounts a
      ON g.fiscal_year = a.fiscal_year
     AND g.transaction_type_name = a.transaction_type_name
     AND g.usg_sector_id = a.usg_sector_id
    LEFT JOIN year_totals yt
      ON g.fiscal_year = yt.fiscal_year
     AND g.transaction_type_name = yt.transaction_type_name
),
sector_stats AS (
    SELECT
        transaction_type_name,
        usg_sector_id,
        MAX(usg_sector_name) AS usg_sector_name,
        MAX(usg_category_name) AS usg_category_name,
        SUM(amount_usd) AS pooled_amount_usd,
        AVG(amount_usd) AS avg_annual_amount_usd,
        AVG(annual_share) AS avg_annual_share
    FROM merged
    GROUP BY transaction_type_name, usg_sector_id
),
totals AS (
    SELECT transaction_type_name, SUM(pooled_amount_usd) AS pooled_total_usd
    FROM sector_stats
    GROUP BY transaction_type_name
)
SELECT
    ss.transaction_type_name,
    ss.usg_category_name,
    ss.usg_sector_name,
    ss.pooled_amount_usd,
    ss.pooled_amount_usd / NULLIF(t.pooled_total_usd, 0) AS pooled_share,
    ss.avg_annual_amount_usd,
    ss.avg_annual_share
FROM sector_stats ss
JOIN totals t USING (transaction_type_name)
ORDER BY ss.transaction_type_name, pooled_share DESC;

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
--
-- FY2024 appears only in baseline_2010_2024 here (it is the terminal year of
-- the historical period). For standalone FY2024 figures use query 5 or 13.
-- The former `WHEN fiscal_year = 2024 THEN 'fy2024'` branch was unreachable
-- because BETWEEN 2010 AND 2024 matched first; it has been removed.
-- -----------------------------------------------------------------------------
WITH agency_sector AS (
    SELECT
        CASE
            WHEN fiscal_year BETWEEN 2010 AND 2024 THEN 'baseline_2010_2024'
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
--    Note: `country_id IS NOT NULL` includes World and regional aggregate
--    entries (country_id >= 1000), which have a geographic classification
--    but are not individual countries. Add `AND country_id < 1000` to the
--    CASE condition to restrict to individual countries only.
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
--    Global denominator uses ALL country-attributed obligations (not just the
--    threshold-eligible subset), so the reference basket is consistent.
--    Corrected: `global_sector` previously referenced the undefined CTE
--    `country_sector_filtered`; the correct source is `country_sector`.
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
      AND country_id < 1000
    GROUP BY country_id, usg_sector_id
),
country_totals_all AS (
    SELECT country_id, SUM(amount_usd) AS country_total_usd
    FROM country_sector
    GROUP BY country_id
),
eligible_countries AS (
    SELECT country_id
    FROM country_totals_all
    WHERE country_total_usd >= 1000000000
),
country_sector_display AS (
    SELECT cs.*
    FROM country_sector cs
    JOIN eligible_countries ec USING (country_id)
),
global_sector AS (
    SELECT usg_sector_id, SUM(amount_usd) AS global_sector_usd
    FROM country_sector
    GROUP BY usg_sector_id
),
global_total AS (
    SELECT SUM(global_sector_usd) AS global_total_usd
    FROM global_sector
)
SELECT
    c.country_name,
    s.usg_sector_name,
    csd.amount_usd,
    csd.amount_usd / NULLIF(ct.country_total_usd, 0) AS country_sector_share,
    gs.global_sector_usd / NULLIF(gt.global_total_usd, 0) AS global_sector_share,
    (csd.amount_usd / NULLIF(ct.country_total_usd, 0))
      / NULLIF(gs.global_sector_usd / NULLIF(gt.global_total_usd, 0), 0) AS location_quotient
FROM country_sector_display csd
JOIN country_totals_all ct USING (country_id)
JOIN aid_ledger.dim_country c ON csd.country_id = c.country_id
JOIN global_sector gs USING (usg_sector_id)
JOIN aid_ledger.dim_usg_sector s USING (usg_sector_id)
CROSS JOIN global_total gt
ORDER BY location_quotient DESC;

-- -----------------------------------------------------------------------------
-- 9) Country-sector specialization, immediate sequence lens (FY2024-2026)
--    Global denominator uses all country-attributed obligations per year.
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
      AND country_id < 1000
    GROUP BY fiscal_year, transaction_type_name, country_id, usg_sector_id
),
country_totals_all AS (
    SELECT fiscal_year, transaction_type_name, country_id, SUM(amount_usd) AS country_total_usd
    FROM country_sector
    GROUP BY fiscal_year, transaction_type_name, country_id
),
eligible_countries AS (
    SELECT fiscal_year, transaction_type_name, country_id
    FROM country_totals_all
    WHERE country_total_usd >= 100000000
),
country_sector_display AS (
    SELECT cs.*
    FROM country_sector cs
    JOIN eligible_countries ec
      ON cs.fiscal_year = ec.fiscal_year
     AND cs.transaction_type_name = ec.transaction_type_name
     AND cs.country_id = ec.country_id
),
global_sector AS (
    SELECT fiscal_year, transaction_type_name, usg_sector_id, SUM(amount_usd) AS global_sector_usd
    FROM country_sector
    GROUP BY fiscal_year, transaction_type_name, usg_sector_id
),
global_totals AS (
    SELECT fiscal_year, transaction_type_name, SUM(global_sector_usd) AS global_total_usd
    FROM global_sector
    GROUP BY fiscal_year, transaction_type_name
)
SELECT
    csd.fiscal_year,
    c.country_name,
    s.usg_sector_name,
    csd.amount_usd,
    csd.amount_usd / NULLIF(ct.country_total_usd, 0) AS country_sector_share,
    gs.global_sector_usd / NULLIF(gt.global_total_usd, 0) AS global_sector_share,
    (csd.amount_usd / NULLIF(ct.country_total_usd, 0))
      / NULLIF(gs.global_sector_usd / NULLIF(gt.global_total_usd, 0), 0) AS location_quotient
FROM country_sector_display csd
JOIN country_totals_all ct
  ON csd.fiscal_year = ct.fiscal_year
 AND csd.transaction_type_name = ct.transaction_type_name
 AND csd.country_id = ct.country_id
JOIN global_sector gs
  ON csd.fiscal_year = gs.fiscal_year
 AND csd.transaction_type_name = gs.transaction_type_name
 AND csd.usg_sector_id = gs.usg_sector_id
JOIN global_totals gt
  ON csd.fiscal_year = gt.fiscal_year
 AND csd.transaction_type_name = gt.transaction_type_name
JOIN aid_ledger.dim_country c ON csd.country_id = c.country_id
JOIN aid_ledger.dim_usg_sector s ON csd.usg_sector_id = s.usg_sector_id
ORDER BY csd.fiscal_year, location_quotient DESC;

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

-- -----------------------------------------------------------------------------
-- 11) Annual obligations-vs-disbursements relationship (FY2010-FY2026)
-- -----------------------------------------------------------------------------
WITH annual AS (
    SELECT
        fiscal_year,
        SUM(CASE WHEN transaction_type_name = 'Obligations' THEN current_amount ELSE 0 END) AS obligations_usd,
        SUM(CASE WHEN transaction_type_name = 'Disbursements' THEN current_amount ELSE 0 END) AS disbursements_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year BETWEEN 2010 AND 2026
    GROUP BY fiscal_year
)
SELECT
    fiscal_year,
    obligations_usd,
    disbursements_usd,
    obligations_usd - disbursements_usd AS obligations_minus_disbursements,
    disbursements_usd / NULLIF(obligations_usd, 0) AS disbursements_over_obligations
FROM annual
ORDER BY fiscal_year;

-- -----------------------------------------------------------------------------
-- 12) Country concentration: top 5 / top 10 shares by period
--
-- FY2024 appears only in baseline_2010_2024; it is not a standalone period
-- in this query. For standalone FY2024 figures, see query 13.
-- The former `WHEN fiscal_year = 2024 THEN 'fy2024'` branch was unreachable
-- because BETWEEN 2010 AND 2024 matched first; it has been removed.
-- -----------------------------------------------------------------------------
WITH country_year AS (
    SELECT
        fiscal_year,
        transaction_type_name,
        country_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name IN ('Obligations', 'Disbursements')
      AND fiscal_year BETWEEN 2010 AND 2026
      AND country_id IS NOT NULL
      AND country_id < 1000
    GROUP BY fiscal_year, transaction_type_name, country_id
),
periodized AS (
    SELECT
        CASE
            WHEN fiscal_year BETWEEN 2010 AND 2024 THEN 'baseline_2010_2024'
            WHEN fiscal_year = 2025 THEN 'fy2025'
            WHEN fiscal_year = 2026 THEN 'fy2026_partial'
        END AS period_label,
        transaction_type_name,
        country_id,
        CASE
            WHEN fiscal_year BETWEEN 2010 AND 2024 THEN SUM(amount_usd) OVER (PARTITION BY transaction_type_name, country_id)
            ELSE amount_usd
        END AS period_amount_usd,
        fiscal_year
    FROM country_year
),
dedup AS (
    SELECT DISTINCT period_label, transaction_type_name, country_id, period_amount_usd
    FROM periodized
    WHERE period_label IS NOT NULL
),
ranked AS (
    SELECT
        period_label,
        transaction_type_name,
        country_id,
        period_amount_usd,
        ROW_NUMBER() OVER (PARTITION BY period_label, transaction_type_name ORDER BY period_amount_usd DESC) AS rn,
        SUM(period_amount_usd) OVER (PARTITION BY period_label, transaction_type_name) AS period_total_usd
    FROM dedup
)
SELECT
    period_label,
    transaction_type_name,
    SUM(CASE WHEN rn <= 5 THEN period_amount_usd ELSE 0 END) / NULLIF(MAX(period_total_usd), 0) AS top5_share,
    SUM(CASE WHEN rn <= 10 THEN period_amount_usd ELSE 0 END) / NULLIF(MAX(period_total_usd), 0) AS top10_share
FROM ranked
GROUP BY period_label, transaction_type_name
ORDER BY period_label, transaction_type_name;

-- -----------------------------------------------------------------------------
-- 13) Country profile changes in immediate sequence (FY2024-FY2026), obligations
-- -----------------------------------------------------------------------------
WITH country_year AS (
    SELECT
        fiscal_year,
        country_id,
        SUM(current_amount) AS amount_usd
    FROM aid_ledger.fact_assistance_transaction
    WHERE transaction_type_name = 'Obligations'
      AND fiscal_year IN (2024, 2025, 2026)
      AND country_id IS NOT NULL
      AND country_id < 1000
    GROUP BY fiscal_year, country_id
),
year_totals AS (
    SELECT fiscal_year, SUM(amount_usd) AS year_total_usd
    FROM country_year
    GROUP BY fiscal_year
)
SELECT
    c.country_name,
    SUM(CASE WHEN cy.fiscal_year = 2024 THEN cy.amount_usd ELSE 0 END) AS amount_fy2024,
    SUM(CASE WHEN cy.fiscal_year = 2025 THEN cy.amount_usd ELSE 0 END) AS amount_fy2025,
    SUM(CASE WHEN cy.fiscal_year = 2026 THEN cy.amount_usd ELSE 0 END) AS amount_fy2026_partial,
    SUM(CASE WHEN cy.fiscal_year = 2025 THEN cy.amount_usd ELSE 0 END)
      - SUM(CASE WHEN cy.fiscal_year = 2024 THEN cy.amount_usd ELSE 0 END) AS abs_diff_2025_vs_2024,
    SUM(CASE WHEN cy.fiscal_year = 2026 THEN cy.amount_usd ELSE 0 END)
      - SUM(CASE WHEN cy.fiscal_year = 2025 THEN cy.amount_usd ELSE 0 END) AS abs_diff_2026_vs_2025,
    SUM(CASE WHEN cy.fiscal_year = 2024 THEN cy.amount_usd / NULLIF(yt.year_total_usd, 0) ELSE 0 END) AS share_fy2024,
    SUM(CASE WHEN cy.fiscal_year = 2025 THEN cy.amount_usd / NULLIF(yt.year_total_usd, 0) ELSE 0 END) AS share_fy2025,
    SUM(CASE WHEN cy.fiscal_year = 2026 THEN cy.amount_usd / NULLIF(yt.year_total_usd, 0) ELSE 0 END) AS share_fy2026_partial
FROM country_year cy
JOIN year_totals yt USING (fiscal_year)
JOIN aid_ledger.dim_country c ON cy.country_id = c.country_id
GROUP BY c.country_name
ORDER BY abs_diff_2026_vs_2025 DESC;

-- -----------------------------------------------------------------------------
-- 14) FY2026 reconciliation localization by country (official vs loaded)
-- -----------------------------------------------------------------------------
-- This query requires loading by-country raw JSON into a table if desired.
-- In this project, localization is computed in Python by joining:
--   - fact country totals (FY2026)
--   - data/raw/foreignassistance/by_country_fy2026.json
-- and then differencing by country_code + transaction_type_name.
