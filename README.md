# The Aid Ledger: R.I.P., USAID

A reproducible data-journalism project examining U.S. foreign assistance before and after the 2025 USAID restructuring, using ForeignAssistance.gov API data.

## What this project does

This project builds an end-to-end analytical pipeline — API extraction, PostgreSQL data warehouse, SQL analysis, and a Quarto publication — to answer a descriptive question: What did U.S. foreign assistance fund across FY2010–2026, who was attributed as funding and managing agencies, where did it go, and what do the preliminary FY2026 numbers show?

**Demonstrates:**
- API data acquisition with pagination, retry logic, and extraction manifests
- Python ETL with staging → dimensional → fact loading into PostgreSQL
- PostgreSQL relational modeling (`NUMERIC(18,2)` financial precision, FK constraints, indexed analytical queries)
- Data quality: full OUTER JOIN reconciliation against official API aggregates
- SQL analytical library with documented query intent and denominator choices
- Plotly data visualization with dual light/dark Observatory theming
- Data storytelling in Quarto: narrative, findings-first chart titles, methods transparency

## Scope

- Coverage: FY2010–FY2026 (FY2026 is a partial reporting year).
- Measures: Obligations (commitments) and Disbursements (payments), kept separate throughout.
- Analysis dimensions: recipient countries, managing agencies, funding agencies, USG sector classification.

## Data source

- API UI: `https://foreignassistance.gov/api-docs`
- API base: `https://foreignassistance.gov/api/data-api`
- Primary endpoint (transaction-level): `complete-data.json` — ~1.2M records across FY2010–2026
- Reconciliation endpoint (official aggregate): `by-country.json`

## Repository structure

```text
.
├─ data/
│  ├─ raw/                       # Raw API snapshots (gitignored except .gitkeep)
│  │  └─ foreignassistance/      # complete_data_fyNNNN.jsonl.gz + by_country_fyNNNN.json
│  └─ processed/                 # Extraction manifest and validation report (gitignored)
├─ docs/                         # Rendered Quarto HTML site (committed)
├─ reports/
│  ├─ index.qmd                  # Quarto source document
│  ├─ scripts/
│  │  └─ site.js                 # Copyright year update + scroll helper
│  └─ themes/                    # Observatory SCSS themes (light + dark variants)
│     ├─ _base.scss              # Shared components
│     ├─ observatory-light.scss
│     └─ observatory-dark.scss
├─ scripts/
│  └─ run_pipeline.py            # Pipeline entry point
├─ sql/
│  ├─ schema.sql                 # PostgreSQL DDL (all tables + indexes)
│  └─ analysis_queries.sql       # Analytical SQL reference library (not auto-executed)
├─ src/
│  └─ aid_ledger/
│     ├─ api.py                  # ForeignAssistance.gov API client
│     ├─ config.py               # Settings from .env, path constants
│     ├─ database.py             # SQLAlchemy engine + schema bootstrapper
│     └─ pipeline.py             # Full ETL pipeline class
├─ _quarto.yml                   # Quarto site configuration
├─ requirements.txt
├─ .env.example
└─ LICENSE.md / LICENSE-CODE.md
```

## Setup

1. Clone the repository and copy `.env.example` to `.env`.
2. Fill in your PostgreSQL credentials in `.env`.
3. Create a Python environment and install dependencies.

```powershell
python -m venv .venv
.\.venv\Scripts\python -m pip install -r requirements.txt
```

## Environment variables

| Variable | Description |
|---|---|
| `DB_HOST` | PostgreSQL host (e.g. `localhost`) |
| `DB_PORT` | Port (default `5432`) |
| `DB_NAME` | Database name |
| `DB_USER` | Username |
| `DB_PASSWORD` | Password |

Credentials are read via `python-dotenv`. They are never hardcoded.

## Run the pipeline

Full extraction and load (FY2010–2026):

```powershell
.\.venv\Scripts\python scripts\run_pipeline.py --start-year 2010 --end-year 2026
```

Reload from existing raw files (skips API extraction):

```powershell
.\.venv\Scripts\python scripts\run_pipeline.py --start-year 2010 --end-year 2026 --skip-extract
```

**What the pipeline does:**

1. Fetches paginated transaction data per fiscal year from `complete-data.json`.
2. Fetches `by-country.json` per year for reconciliation.
3. Saves raw files under `data/raw/foreignassistance/`.
4. Loads data into PostgreSQL (`aid_ledger` schema) via staging → dimension → fact tables.
5. Runs a full-outer-join reconciliation against official by-country API aggregates.
6. Writes two artifacts to `data/processed/`:
   - `extraction_manifest.json` — record counts, pagination metadata, frontend reporting status, OpenAPI snapshot
   - `validation_report.json` — row counts, reconciliation results, pass/fail flag

A stderr warning is printed if any fiscal year/transaction type fails reconciliation.

## Rerun behavior

The pipeline is designed for safe full-refresh reruns:

- All `aid_ledger` tables are truncated before each load.
- Data is reloaded from raw snapshot files for the requested fiscal-year range.
- A new ETL `run_id` (UUID) is recorded in `aid_ledger.etl_run` on each run.

## Data model

| Table | Purpose |
|---|---|
| `etl_run` | One row per pipeline execution; links all loaded data to its extraction |
| `stg_transactions` | Verbatim staging of every API field |
| `dim_country` | Recipient countries with region and income group |
| `dim_managing_agency` | Agencies that managed programs |
| `dim_funding_agency` | Agencies attributed as funding sources |
| `dim_usg_sector` | USG sector classification (category → sector) |
| `fact_assistance_transaction` | One row per transaction; foreign keys to all dimension tables |
| `reconciliation_api_totals` | Official totals from the by-country API endpoint |
| `dq_reconciliation_results` | Loaded vs. official totals per fiscal year / transaction type |

Monetary amounts use `NUMERIC(18,2)` throughout to avoid floating-point accumulation.

## Analytical SQL

`sql/analysis_queries.sql` is a reference library documenting the analytical logic for all queries used in the report. It is **not** automatically executed by the pipeline or the Quarto report (the report runs equivalent inline queries). Consult this file when auditing report results or extending the analysis.

Queries cover: sector composition, agency roles, annual trends, country concentration, country-sector specialization (location quotient), and reconciliation.

## Render the report

```powershell
quarto render
```

Output is written to `docs/index.html`. The report supports light and dark modes via the Observatory SCSS themes; Plotly charts are rendered in matching themes via CSS toggling.

## Validation

FY2010–2025 reconcile exactly against official API aggregates. FY2026 shows two small discrepancies localized to Myanmar:

- Disbursements: +$21.7M (0.158% of FY2026 total)
- Obligations: −$359K (0.005% of FY2026 total)

These differences do not affect any headline finding.

## Definitions

- **Obligations** — formal commitments to spend (recorded when funds are awarded).
- **Disbursements** — actual cash payments made.
- **FY2026** — partial reporting year. Figures will change as reporting continues.
- **Funding agency** — agency attributed as the appropriations/budget source.
- **Managing agency** — agency responsible for executing and managing programs.
- These two roles are frequently different for the same transaction.

## License

Original written content, documentation, and visualizations: [CC BY 4.0](LICENSE.md).
Source code: [MIT License](LICENSE-CODE.md).
Third-party data subject to ForeignAssistance.gov terms of use.

## Author

Bryan Johns, December 2026
[bryan.johns@informedwanderer.com](mailto:bryan.johns@informedwanderer.com) | [LinkedIn](https://www.linkedin.com/in/b-johns/) | [GitHub](https://github.com/johbry17) | [Portfolio](https://informedwanderer.com)
— Fluent in Data. Fluent in Human.
