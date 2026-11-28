CREATE SCHEMA IF NOT EXISTS aid_ledger;

CREATE TABLE IF NOT EXISTS aid_ledger.etl_run (
    run_id uuid PRIMARY KEY,
    start_year integer NOT NULL,
    end_year integer NOT NULL,
    extracted_at_utc timestamptz NOT NULL,
    source_url text NOT NULL
);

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

CREATE TABLE IF NOT EXISTS aid_ledger.dim_managing_agency (
    managing_agency_id integer PRIMARY KEY,
    managing_agency_acronym text,
    managing_agency_name text
);

CREATE TABLE IF NOT EXISTS aid_ledger.dim_funding_agency (
    funding_agency_id integer PRIMARY KEY,
    funding_agency_acronym text,
    funding_agency_name text
);

CREATE TABLE IF NOT EXISTS aid_ledger.dim_usg_sector (
    usg_sector_id integer PRIMARY KEY,
    usg_sector_name text,
    usg_category_id integer,
    usg_category_name text
);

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

CREATE TABLE IF NOT EXISTS aid_ledger.reconciliation_api_totals (
    run_id uuid NOT NULL REFERENCES aid_ledger.etl_run(run_id),
    fiscal_year integer NOT NULL,
    transaction_type_name text NOT NULL,
    official_amount numeric(18,2) NOT NULL
);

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
