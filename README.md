# The Aid Ledger: R.I.P., USAID

Data pipeline for analyzing U.S. foreign assistance composition around the 2025 USAID restructuring period, using ForeignAssistance.gov API data.

## Scope

- Focus: recipient countries, managing/funding agencies, sectors, fiscal years, obligations, and disbursements.
- Coverage target: FY2010-FY2026 (FY2026 is included as a partial reporting year).
- Deliverable: reproducible extraction + ETL into PostgreSQL, with data quality checks and analytical SQL.

## Data source

- API docs/UI host: `https://foreignassistance.gov/api-docs`
- API base used by this project: `https://foreignassistance.gov/api/data-api`
- Primary endpoint (transaction-level): `complete-data.json`
- Reconciliation endpoint (official aggregate): `by-country.json`

### Why transaction-level data

The `complete-data` endpoint is practical for portfolio-scale ETL: ~1.2M records across FY2010-FY2026, paginated with `per_page` max 1000. This supports all required analysis dimensions while preserving obligations/disbursements separation.

## Repository structure

```text
.
├─ data/
│  ├─ raw/                  # raw JSON snapshots (gitignored except .gitkeep)
│  └─ processed/            # manifests + validation reports
├─ scripts/
│  └─ run_pipeline.py       # command entrypoint
├─ sql/
│  ├─ schema.sql            # PostgreSQL schema DDL
│  └─ analysis_queries.sql  # analytical SQL
├─ src/
│  └─ aid_ledger/
│     ├─ api.py
│     ├─ config.py
│     ├─ database.py
│     └─ pipeline.py
├─ docs/                    # Rendered Quarto site
├─ _quarto.yml
├─ reports/
│  ├─ scripts/
│  ├─ themes/
│  └─ index.qmd                # Quarto report
├─ LICENSE.md
├─ LICENSE-CODE.md
├─ .env.example
└─ requirements.txt
```

## Setup

1. Create and populate `.env` from `.env.example`.
2. Create a Python environment and install dependencies.
3. Ensure PostgreSQL is running and accessible with the `.env` credentials.

```powershell
python -m venv .venv
.\.venv\Scripts\python -m pip install -r requirements.txt
```

## Environment variables

`.env` keys:

- `DB_HOST`
- `DB_PORT`
- `DB_NAME`
- `DB_USER`
- `DB_PASSWORD`

Credentials are read via `python-dotenv`; they are never hardcoded.

## Run the pipeline

```powershell
.\.venv\Scripts\python scripts\run_pipeline.py --start-year 2010 --end-year 2026
```

If raw files already exist and you only want to reload PostgreSQL:

```powershell
.\.venv\Scripts\python scripts\run_pipeline.py --start-year 2010 --end-year 2026 --skip-extract
```

What this does:

1. Extracts raw paginated transaction data per fiscal year from `complete-data.json`.
2. Extracts `by-country.json` for reconciliation.
3. Saves raw files locally under `data/raw/foreignassistance/`.
4. Loads to PostgreSQL (`aid_ledger` schema) through staging + dimensional/fact tables.
5. Runs reconciliation checks against official by-country aggregates.
6. Writes artifacts to `data/processed/`:
   - `extraction_manifest.json`
   - `validation_report.json`

## Rerun behavior

The pipeline is designed for safe reruns (full refresh):

- Existing target tables in `aid_ledger` are truncated.
- Data is reloaded from fresh extraction for the selected fiscal-year range.
- A new ETL `run_id` is recorded in `aid_ledger.etl_run`.

## Data model

- `aid_ledger.dim_country`
- `aid_ledger.dim_managing_agency`
- `aid_ledger.dim_funding_agency`
- `aid_ledger.dim_usg_sector`
- `aid_ledger.fact_assistance_transaction`
- Support tables: `stg_transactions`, `etl_run`, `reconciliation_api_totals`, `dq_reconciliation_results`

The fact table preserves transaction type (`Obligations` vs `Disbursements`) explicitly.

## Validation and quality checks

Implemented checks:

- Fiscal-year coverage in loaded fact table.
- Reconciliation of fact totals to official `by-country` API totals by FY and transaction type.
- Validation output persisted in `data/processed/validation_report.json`.

## Analytical SQL

Use queries in `sql/analysis_queries.sql` to answer:

- Distribution across sectors
- Managing agencies by sector
- Sectoral composition over time
- Country-level distinctive compositions
- Changes between FY2025 and FY2026 (with FY2026 partial framing)

## Publication

Single-page Quarto publication source:

- `reports/index.qmd`

Render to `docs/`:

```powershell
quarto render
```

Rendered output:

- `docs/index.html`

## Definitions and limitations

- `transaction_type_name = Obligations` and `Disbursements` are distinct measures and should not be combined unless explicitly intended.
- FY2026 is treated as **partial/in-progress reporting** (frontend metadata indicators and lower record volume vs prior years).
- Data quality reflects source updates from ForeignAssistance.gov and may change as source systems revise records.

## License

Original written content, documentation, and visualizations are licensed under [CC BY 4.0](LICENSE.md). Source code is licensed separately under the [MIT License](LICENSE-CODE).

Third-party data and materials are subject to their respective licenses and terms of use.

## Author

Bryan Johns, December 2026 
[bryan.johns@informedwanderer.com](mailto:bryan.johns@informedwanderer.com) | [LinkedIn](https://www.linkedin.com/in/b-johns/) | [GitHub](https://github.com/johbry17) | [Portfolio](https://informedwanderer.com)  
— Fluent in Data. Fluent in Human.