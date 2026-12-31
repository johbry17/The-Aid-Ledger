# The Aid Ledger: R.I.P., USAID

**Following the Money Before and After USAID's Dismantlement**

A reproducible analytical pipeline tracking U.S. foreign assistance obligations and disbursements from FY2010 through the 2025 institutional transition.

🔗 [Read the published study](https://johbry17.github.io/The-Aid-Ledger/reports/)

## Table of Contents

- [What This Project Investigates](#what-this-project-investigates)
- [Key Findings](#key-findings)
- [Figures](#figures)
- [Research Design](#research-design)
- [Data Sources](#data-sources)
- [Tools and Technologies](#tools-and-technologies)
- [Repository Structure](#repository-structure)
- [Setup](#setup)
- [Run the Pipeline](#run-the-pipeline)
- [Render the Report](#render-the-report)
- [Data Quality and Limitations](#data-quality-and-limitations)
- [License](#license)
- [Author](#author)

---

## What this project investigates

For more than sixty years, USAID was the institutional embodiment of U.S. foreign aid. In early 2025 it was effectively dismantled — workforce cut, programs stopped, functions transferred to the State Department. The practical consequences for programs and recipients are still unfolding.

This project uses ForeignAssistance.gov transaction-level data to follow the financial record. The research question is descriptive: what did U.S. foreign assistance fund across FY2010–2026, who was attributed as funding and managing agencies, where did it go, and what do the preliminary FY2026 numbers show?

**Important definitions.** *Obligations* are formal commitments to spend, recorded when funds are awarded. *Disbursements* are actual cash payments made. These measure different things and are kept separate throughout. *Funding agency* is the appropriations source; *managing agency* is the entity responsible for executing programs. These roles are frequently different for the same transaction, and the data records both separately.

The analysis covers two lenses:

- **Historical baseline (FY2010–2024):** fifteen years of portfolio structure before the institutional transition
- **Transition sequence (FY2024–2026):** FY2024 as the final pre-disruption year and FY2026 as preliminary evidence of the new state

FY2026 data is preliminary recorded amounts and will change as reporting is completed.

---

## Key findings

**1. Sharp contraction.** Annual obligations were broadly stable at roughly $45–55 billion from FY2010–2021, then surged above $100 billion in FY2023 driven by Ukraine supplemental appropriations. Recorded FY2025 obligations fell roughly 50% from FY2024; preliminary FY2026 obligations stand at a small fraction of the fifteen-year baseline average. See [§ Scale contraction](https://johbry17.github.io/The-Aid-Ledger/reports/#sec-contraction).

**2. Historical portfolio structure.** Across the FY2010–2024 baseline, Stabilization & Security Reform led all sectors at roughly 24% of pooled obligations — reflecting the post-9/11 strategic orientation and large multi-year commitments in Afghanistan, Iraq, and counterterrorism programs. HIV/AIDS (PEPFAR) and Protection & Solutions (refugee and humanitarian response) were the next largest components. See [§ The historical portfolio](https://johbry17.github.io/The-Aid-Ledger/reports/#sec-portfolio).

**3. A divergence in institutional roles.** USAID's recorded *funding* share rose from roughly 30% in FY2024 to above 60% in FY2026, while its *managing* share declined over the same period. State's managing share rose substantially. These are administrative financial attributions — which agency was designated in the system for each role — not evidence of operational control. See [§ Funding and managing agencies](https://johbry17.github.io/The-Aid-Ledger/reports/#sec-agencies).

**4. Rising geographic concentration.** The top 10 recipients accounted for 57.3% of country-attributed baseline obligations (FY2010–2024), rising to 71.8% in FY2025 and 75.2% in preliminary FY2026. This reflects disproportionate cuts to smaller and mid-tier programs, not an increase in aid to the top recipients — their absolute amounts also declined. See [§ Geography](https://johbry17.github.io/The-Aid-Ledger/reports/#sec-geography).

**5. Disbursements exceed obligations in FY2026.** Preliminary FY2026 disbursements exceed obligations by approximately 1.95:1 — the widest margin in the dataset. New obligations collapsed while payments against large prior-year commitments (FY2022–2024) continued.

**6. Strong data quality.** FY2010–2025 reconcile exactly against official API aggregates. The only FY2026 discrepancy is localized to Ecuador (~$2.6 million in disbursements, ~$4.6 million in obligations), each less than 0.07% of the respective FY2026 total. See [§ Data quality](https://johbry17.github.io/The-Aid-Ledger/reports/#sec-reconciliation).

---

## Figures

![Annual obligations and disbursements FY2010–2026, light theme.](reports/output/figures/annual_trend_light.png#gh-light-mode-only)  
![Annual obligations and disbursements FY2010–2026, dark theme.](reports/output/figures/annual_trend_dark.png#gh-dark-mode-only)

*Annual obligations and disbursements (FY2010–2026, nominal USD). The Ukraine supplemental appropriations drove the FY2022–2023 spike. FY2026 is preliminary recorded amounts.*

![USAID funding share rose while managing share fell FY2024–2026, light theme.](reports/output/figures/agency_shares_light.png#gh-light-mode-only)  
![USAID funding share rose while managing share fell FY2024–2026, dark theme.](reports/output/figures/agency_shares_dark.png#gh-dark-mode-only)

*USAID's recorded funding share rose sharply from FY2024 to FY2026 while its managing share declined. State's managing share rose. USAID, State, and DoD are shown individually; all other agencies are consolidated as "Other agencies" (an aggregate, not a single entity). Denominator: agency-attributed obligations only.*

![Top 10 sectors by pooled share FY2010–2024, light theme.](reports/output/figures/baseline_sectors_light.png#gh-light-mode-only)  
![Top 10 sectors by pooled share FY2010–2024, dark theme.](reports/output/figures/baseline_sectors_dark.png#gh-dark-mode-only)

*Top 10 sectors by pooled share of obligations and disbursements (FY2010–2024). Security, public health, and humanitarian response dominated the fifteen-year portfolio. Chart labels are abbreviated; full sector names appear in hover text and in the accompanying table in the report.*

![Recipient concentration as the portfolio contracted, light theme.](reports/output/figures/concentration_light.png#gh-light-mode-only)  
![Recipient concentration as the portfolio contracted, dark theme.](reports/output/figures/concentration_dark.png#gh-dark-mode-only)

*Recipient concentration by period (obligations). The top-10 share rose from 57.3% across the FY2010–2024 baseline to 75.2% in preliminary FY2026. Denominator excludes World and regional aggregate entries.*

Both light and dark variants of these figures are available in [`reports/output/figures/`](reports/output/figures/).

---

## Research design

**Unit of analysis:** Individual assistance transactions; one row per record in the ForeignAssistance.gov API.

**Sample:** 1,213,315 total fact rows (all transaction types, FY2010–2026). All financial analysis is restricted to Obligations and Disbursements. `Appropriated and Planned` and `President's Budget Requests` are budget planning categories stored in the database but excluded from every calculation.

**Analytical dimensions:** sector composition, agency role attribution, annual trends, country concentration, country-level changes, disbursements-to-obligations ratio.

**Monetary amounts:** Nominal (current-year) USD as reported by the API. All aggregates computed with `NUMERIC(18,2)` PostgreSQL arithmetic; no floating-point accumulation.

**Country concentration denominator:** Country-attributed transactions only. World and regional aggregate entries (source country IDs ≥ 1000) are excluded from concentration metrics.

---

## Data sources

| Source | Description |
|--------|-------------|
| [ForeignAssistance.gov Data API](https://foreignassistance.gov/api-docs) | Primary data source |
| `complete-data.json` | Transaction-level records (~1.2M rows, FY2010–2026) |
| `by-country.json` | Official aggregate totals by country/year/type, used for reconciliation |
| Status endpoint | `https://foreignassistance.gov/static/site_updated_date.json` |

Third-party data subject to ForeignAssistance.gov terms of use.

---

## Tools and technologies

- **Python:** `requests`, `pandas`, `SQLAlchemy`, `plotly`, `python-dotenv`, `kaleido`
- **Database:** PostgreSQL with `psycopg2`; `NUMERIC(18,2)` financial precision throughout
- **Visualization:** Plotly Express with custom Observatory light/dark themes
- **Publishing:** Quarto website rendered to `docs/`; deployed to GitHub Pages
- **Pipeline:** Custom Python ETL (`src/aid_ledger/`): paginated extraction, staging → dimension → fact loading, reconciliation

---

## Repository structure

```
.
├── data/
│   ├── raw/                        # API snapshots (gitignored except .gitkeep)
│   │   └── foreignassistance/      # complete_data_fyNNNN.jsonl.gz + by_country_fyNNNN.json
│   └── processed/                  # Extraction manifest and validation report (gitignored)
├── docs/                           # Rendered Quarto HTML site (committed; GitHub Pages)
├── reports/
│   ├── index.qmd                   # Quarto source (all analysis, queries, and charts)
│   ├── output/figures/             # Exported static figures (light + dark variants)
│   ├── scripts/site.js             # Copyright year + scroll helper
│   └── themes/                     # Observatory SCSS (light + dark)
├── scripts/run_pipeline.py         # Pipeline entry point
├── sql/
│   ├── schema.sql                  # PostgreSQL DDL
│   └── analysis_queries.sql        # Analytical SQL reference library
├── src/aid_ledger/
│   ├── api.py                      # ForeignAssistance.gov API client
│   ├── config.py                   # Settings and path constants
│   ├── database.py                 # SQLAlchemy engine + schema bootstrapper
│   └── pipeline.py                 # Full ETL pipeline class
├── _quarto.yml
├── requirements.txt
└── .env.example
```

---

## Setup

1. Clone the repository and copy `.env.example` to `.env`.
2. Fill in your PostgreSQL credentials.
3. Create a virtual environment and install dependencies.

```bash
python -m venv .venv
.venv/Scripts/python -m pip install -r requirements.txt
```

| Variable | Description |
|----------|-------------|
| `DB_HOST` | PostgreSQL host (e.g., `localhost`) |
| `DB_PORT` | Port (default `5432`) |
| `DB_NAME` | Database name |
| `DB_USER` | Username |
| `DB_PASSWORD` | Password |

Credentials are read via `python-dotenv` and are never hardcoded.

---

## Run the pipeline

Full extraction and load (FY2010–2026):

```bash
.venv/Scripts/python scripts/run_pipeline.py --start-year 2010 --end-year 2026
```

Reload from existing raw files (skips API extraction):

```bash
.venv/Scripts/python scripts/run_pipeline.py --start-year 2010 --end-year 2026 --skip-extract
```

**Pipeline steps:**
1. Fetches paginated transaction data from `complete-data.json` per fiscal year.
2. Fetches `by-country.json` per year for reconciliation.
3. Saves compressed raw files to `data/raw/foreignassistance/`.
4. Loads into PostgreSQL through staging → dimension → fact tables; all `aid_ledger` tables are truncated before each load.
5. Runs full-outer-join reconciliation against official by-country totals.
6. Writes `data/processed/extraction_manifest.json` and `data/processed/validation_report.json`.

---

## Render the report

```powershell
quarto render
```

Output is written to `docs/reports/index.html`. The report supports light and dark modes via Observatory SCSS themes; Plotly charts render in matching themes via CSS toggling.

**Figure export** runs automatically on each render, saving selected figures to `reports/output/figures/` as PNG at 2× resolution (light and dark variants). Requires `kaleido` (included in `requirements.txt`).

The `sql/analysis_queries.sql` file is a reference library documenting the analytical logic for all report queries; it is not auto-executed by the pipeline or Quarto.

---

## Data quality and limitations

**Reconciliation:** FY2010–2025 Obligations and Disbursements reconcile exactly against official API aggregates. FY2026 shows small Ecuador discrepancies (~$2.6M disbursements, ~$4.6M obligations), likely reflecting different update schedules between the two API endpoints at extraction time. These are immaterial to any headline finding. See `data/processed/validation_report.json`.

**FY2026 is preliminary.** All FY2026 figures are partial-year recorded amounts. Sector composition, agency attribution, country distribution, and aggregate totals will change as reporting is completed.

**Budget planning types excluded.** `Appropriated and Planned` and `President's Budget Requests` are stored in the fact table but excluded from all calculations. They are budget planning categories, not financial flows.

**Administrative attribution ≠ operational control.** The data records which agency was designated as funder or manager on each transaction record. It does not establish which agency executed programs, supervised staff, or controlled activities on the ground.

**Negative obligations** (deobligations) are preserved as reported; they reduce totals in aggregations.

**Nominal dollars only.** The inflation-adjusted `constant_amount` field is available in the database but not used in this report.

---

## License

Original written content, documentation, research narratives, and visualizations: [CC BY 4.0](LICENSE.md).
Source code: [MIT License](LICENSE-CODE.md).
Third-party data subject to ForeignAssistance.gov terms of use.

**Attribution:** Bryan C. Johns, *The Aid Ledger: R.I.P., USAID*, [https://johbry17.github.io/The-Aid-Ledger/](https://johbry17.github.io/The-Aid-Ledger/)

---

## Author

**Bryan Johns** · December 2026  
[bryan.johns@informedwanderer.com](mailto:bryan.johns@informedwanderer.com) | [LinkedIn](https://www.linkedin.com/in/b-johns/) | [GitHub](https://github.com/johbry17) | [Portfolio](https://informedwanderer.com)  
— Fluent in Data. Fluent in Human.
