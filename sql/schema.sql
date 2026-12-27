/*
=============================================================================
Aid Ledger — PostgreSQL schema
=============================================================================

Data model overview
-------------------
The schema implements a classic staging → dimension → fact pattern for
analytical workloads on ForeignAssistance.gov transaction data.

Staging layer
-------------
  stg_transactions  Receives raw transaction records directly from the API
                    via COPY. Every API field is preserved verbatim, including
                    all dimensional label columns (names, codes, hierarchies).
                    This layer is the audit trail: it shows exactly what the
                    API returned before any transformation. Data here is
                    keyed by run_id and is replaced on each pipeline run.

Dimension tables
----------------
  dim_country           Unique recipient countries with geographic metadata.
  dim_managing_agency   Agencies that managed/implemented programs.
  dim_funding_agency    Agencies attributed as the funding source.
  dim_usg_sector        USG sector classification hierarchy (category → sector).

  Dimensions are populated by selecting DISTINCT values from staging, so they
  reflect exactly the entities present in the loaded transaction set. Foreign
  key constraints on the fact table ensure referential integrity.

Fact table
----------
  fact_assistance_transaction
                    One row per transaction record from the API. Holds the
                    foreign keys to all four dimension tables plus the monetary
                    amounts, fiscal year, transaction type, and supplementary
                    activity-level attributes. `current_amount` is the nominal
                    dollar value as reported; `constant_amount` is
                    inflation-adjusted (may be NULL for recent years).
                    Transaction type (Obligations / Disbursements) is stored
                    both as an integer id and a denormalised text name to
                    support readable queries without an extra join.

Data quality tables
-------------------
  reconciliation_api_totals
                    Official aggregate totals fetched from the by-country API
                    endpoint. Used as the external benchmark for validation.
                    One row per fiscal year × transaction type.

  dq_reconciliation_results
                    Comparison of fact table totals vs official API totals,
                    keyed by run_id × fiscal year × transaction type. A
                    difference_amount of 0 means exact agreement. Non-zero
                    differences are investigated; known FY2026 discrepancies
                    are documented in the validation report.

ETL tracking
------------
  etl_run           One row per pipeline execution (run_id UUID). Links
                    all loaded data to the extraction parameters and date,
                    enabling reproducibility review and future incremental
                    loading if needed.

Monetary amounts
----------------
  All dollar columns use NUMERIC(18,2). This avoids floating-point
  representation errors that would otherwise accumulate across aggregations
  of billions of dollars. Never cast these to FLOAT in analytical queries;
  preserve NUMERIC precision through SUM() and division operations.

Index strategy
--------------
  Indexes cover the four most common analytical filter dimensions:
  fiscal_year + transaction_type, sector, country, and managing agency.
=============================================================================
*/

CREATE SCHEMA IF NOT EXISTS aid_ledger;

-- Tracks each pipeline run. All loaded records reference this table via
-- run_id, so every row in the fact table is traceable to its source extraction.
CREATE TABLE IF NOT EXISTS aid_ledger.etl_run (
    run_id uuid PRIMARY KEY,
    start_year integer NOT NULL,
    end_year integer NOT NULL,
    extracted_at_utc timestamptz NOT NULL,
    source_url text NOT NULL
);

-- Verbatim staging of every API field. Preserved for audit and to allow
-- re-promotion to dimensions/fact without re-fetching from the API.
CREATE TABLE IF NOT EXISTS aid_ledger.stg_transactions (
    country_id integer,
    country_code text,
    country_name text,
    region_id integer,
    region_name text,
    income_group_id integer,
    income_group_name text,
    income_group_acronym text,
    managing_agency_id integer,
    managing_agency_acronym text,
    managing_agency_name text,
    managing_subagency_id text,
    subagency_acronym text,
    subagency_name text,
    channel_category_id integer,
    channel_category_name text,
    channel_subcategory_id integer,
    channel_subcategory_name text,
    channel_id bigint,
    channel_name text,
    dac_category_id integer,
    dac_category_name text,
    dac_sector_code integer,
    dac_sector_name text,
    dac_purpose_code integer,
    dac_purpose_name text,
    usg_category_id integer,
    usg_category_name text,
    usg_sector_id integer,
    usg_sector_name text,
    funding_account_id text,
    funding_account_name text,
    funding_agency_id integer,
    funding_agency_name text,
    funding_agency_acronym text,
    assistance_category_id integer,
    assistance_category_name text,
    aid_type_group_id integer,
    aid_type_group_name text,
    activity_id text,
    submission_id integer,
    activity_name text,
    activity_description text,
    activity_project_number text,
    activity_start_date text,
    activity_end_date text,
    transaction_type_id integer,
    transaction_type_name text,
    fiscal_year integer,
    current_amount numeric(18,2),
    constant_amount numeric(18,2),
    run_id uuid NOT NULL,
    loaded_at_utc timestamptz NOT NULL
);

-- Dimension tables: each holds the unique entities observed in the loaded
-- transaction set. Populated via SELECT DISTINCT from stg_transactions.

-- Recipients: countries, regions, and World Bank income group classifications.
CREATE TABLE IF NOT EXISTS aid_ledger.dim_country (
    country_id integer PRIMARY KEY,
    country_code text,
    country_name text,
    region_id integer,
    region_name text,
    income_group_id integer,
    income_group_name text,
    income_group_acronym text
);

-- The agency that managed/implemented the program (operational responsibility).
CREATE TABLE IF NOT EXISTS aid_ledger.dim_managing_agency (
    managing_agency_id integer PRIMARY KEY,
    managing_agency_acronym text,
    managing_agency_name text
);

-- The agency attributed as the funding source (budget/appropriations lens).
-- Managing and funding agencies for the same transaction often differ.
CREATE TABLE IF NOT EXISTS aid_ledger.dim_funding_agency (
    funding_agency_id integer PRIMARY KEY,
    funding_agency_acronym text,
    funding_agency_name text
);

-- USG sector classification: two-level hierarchy (category -> sector).
CREATE TABLE IF NOT EXISTS aid_ledger.dim_usg_sector (
    usg_sector_id integer PRIMARY KEY,
    usg_sector_name text,
    usg_category_id integer,
    usg_category_name text
);

-- Core analytical table. One row per transaction record from the API.
-- All four dimension foreign keys are nullable (some transactions lack
-- sector or country attribution). transaction_type_name is denormalised
-- for readable queries; transaction_type_id is preserved from the source.
-- current_amount is nominal USD; constant_amount is inflation-adjusted
-- (may be NULL for recent partial years).
CREATE TABLE IF NOT EXISTS aid_ledger.fact_assistance_transaction (
    transaction_sk bigserial PRIMARY KEY,
    run_id uuid NOT NULL REFERENCES aid_ledger.etl_run(run_id),
    country_id integer REFERENCES aid_ledger.dim_country(country_id),
    managing_agency_id integer REFERENCES aid_ledger.dim_managing_agency(managing_agency_id),
    funding_agency_id integer REFERENCES aid_ledger.dim_funding_agency(funding_agency_id),
    usg_sector_id integer REFERENCES aid_ledger.dim_usg_sector(usg_sector_id),
    transaction_type_id integer NOT NULL,
    transaction_type_name text NOT NULL,
    fiscal_year integer NOT NULL,
    current_amount numeric(18,2) NOT NULL,
    constant_amount numeric(18,2),
    activity_id text,
    activity_name text,
    activity_description text,
    activity_project_number text,
    activity_start_date date,
    activity_end_date date,
    funding_account_id text,
    funding_account_name text,
    assistance_category_id integer,
    assistance_category_name text,
    aid_type_group_id integer,
    aid_type_group_name text,
    dac_category_id integer,
    dac_category_name text,
    dac_sector_code integer,
    dac_sector_name text,
    dac_purpose_code integer,
    dac_purpose_name text,
    submission_id integer,
    loaded_at_utc timestamptz NOT NULL
);

-- Official aggregate totals from the by-country API endpoint, used as the
-- external validation benchmark. Summing all rows for a fiscal_year +
-- transaction_type_name pair gives the official total for that year.
CREATE TABLE IF NOT EXISTS aid_ledger.reconciliation_api_totals (
    run_id uuid NOT NULL REFERENCES aid_ledger.etl_run(run_id),
    fiscal_year integer NOT NULL,
    transaction_type_name text NOT NULL,
    official_amount numeric(18,2) NOT NULL
);

-- Validation results: fact table totals vs official API totals.
-- difference_amount = loaded_amount - official_amount.
-- Zero means exact agreement; non-zero is investigated before publication.
CREATE TABLE IF NOT EXISTS aid_ledger.dq_reconciliation_results (
    run_id uuid NOT NULL REFERENCES aid_ledger.etl_run(run_id),
    fiscal_year integer NOT NULL,
    transaction_type_name text NOT NULL,
    loaded_amount numeric(18,2) NOT NULL,
    official_amount numeric(18,2) NOT NULL,
    difference_amount numeric(18,2) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_fact_fy_type ON aid_ledger.fact_assistance_transaction (fiscal_year, transaction_type_name);
CREATE INDEX IF NOT EXISTS idx_fact_sector ON aid_ledger.fact_assistance_transaction (usg_sector_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_fact_country ON aid_ledger.fact_assistance_transaction (country_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_fact_managing_agency ON aid_ledger.fact_assistance_transaction (managing_agency_id, fiscal_year);
