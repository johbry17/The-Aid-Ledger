from __future__ import annotations

import argparse
import gzip
import json
import uuid
from io import StringIO
from decimal import Decimal
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import pandas as pd
from sqlalchemy import text

from aid_ledger.api import ForeignAssistanceApiClient
from aid_ledger.config import PROCESSED_DIR, RAW_DIR, load_settings
from aid_ledger.database import bootstrap_schema, create_pg_engine


RAW_COMPLETE_TEMPLATE = "complete_data_fy{year}.jsonl.gz"
RAW_COUNTRY_TEMPLATE = "by_country_fy{year}.json"
EXTRACTION_MANIFEST = "extraction_manifest.json"
VALIDATION_REPORT = "validation_report.json"


class AidLedgerPipeline:
    def __init__(self, start_year: int, end_year: int, skip_extract: bool = False) -> None:
        self.start_year = start_year
        self.end_year = end_year
        self.years = list(range(start_year, end_year + 1))
        self.skip_extract = skip_extract
        self.settings = load_settings()
        self.api_client = ForeignAssistanceApiClient()
        self.engine = create_pg_engine(self.settings)
        self.run_id = str(uuid.uuid4())

    def ensure_directories(self) -> None:
        RAW_DIR.mkdir(parents=True, exist_ok=True)
        PROCESSED_DIR.mkdir(parents=True, exist_ok=True)

    def extract(self) -> dict[str, Any]:
        extraction_manifest: dict[str, Any] = {
            "run_id": self.run_id,
            "source_base_url": "https://foreignassistance.gov/api/data-api",
            "extracted_at_utc": datetime.now(timezone.utc).isoformat(),
            "years": {},
        }

        for year in self.years:
            complete_data, complete_page_info = self.api_client.fetch_complete_data_by_year(year)
            by_country_data, by_country_page_info = self.api_client.fetch_by_country_by_year(year)

            complete_path = RAW_DIR / RAW_COMPLETE_TEMPLATE.format(year=year)
            country_path = RAW_DIR / RAW_COUNTRY_TEMPLATE.format(year=year)

            with gzip.open(complete_path, "wt", encoding="utf-8") as handle:
                for record in complete_data:
                    handle.write(json.dumps(record))
                    handle.write("\n")

            country_path.write_text(json.dumps(by_country_data, indent=2), encoding="utf-8")

            extraction_manifest["years"][str(year)] = {
                "complete_data_records": len(complete_data),
                "complete_data_page_info": complete_page_info,
                "by_country_records": len(by_country_data),
                "by_country_page_info": by_country_page_info,
                "raw_complete_data_path": str(complete_path),
                "raw_by_country_path": str(country_path),
            }

        extraction_manifest["frontend_reporting_metadata"] = self.api_client.fetch_frontend_reporting_metadata()
        extraction_manifest["openapi_snapshot"] = self.api_client.fetch_openapi_snapshot()
        (PROCESSED_DIR / EXTRACTION_MANIFEST).write_text(
            json.dumps(extraction_manifest, indent=2),
            encoding="utf-8",
        )
        return extraction_manifest

    def _normalize_transactions_df(self, frame: pd.DataFrame) -> pd.DataFrame:
        integer_columns = [
            "country_id",
            "region_id",
            "income_group_id",
            "managing_agency_id",
            "channel_category_id",
            "channel_subcategory_id",
            "channel_id",
            "dac_category_id",
            "dac_sector_code",
            "dac_purpose_code",
            "assistance_category_id",
            "transaction_type_id",
            "current_amount",
            "constant_amount",
            "funding_agency_id",
            "aid_type_group_id",
            "usg_sector_id",
            "submission_id",
            "usg_category_id",
            "fiscal_year",
            "transaction_type_id",
        ]
        numeric_columns = [
            "current_amount",
            "constant_amount",
        ]

        for col in integer_columns:
            if col in frame.columns:
                frame[col] = pd.to_numeric(frame[col], errors="coerce").astype("Int64")

        for col in numeric_columns:
            if col in frame.columns:
                frame[col] = pd.to_numeric(frame[col], errors="coerce")

        for text_col in frame.columns:
            if frame[text_col].dtype == object:
                frame[text_col] = frame[text_col].where(frame[text_col].notna(), None)

        frame["run_id"] = self.run_id
        frame["loaded_at_utc"] = datetime.now(timezone.utc)
        return frame

    def _copy_to_staging(self, frame: pd.DataFrame) -> None:
        target_columns = [
            "country_id",
            "country_code",
            "country_name",
            "region_id",
            "region_name",
            "income_group_id",
            "income_group_name",
            "income_group_acronym",
            "managing_agency_id",
            "managing_agency_acronym",
            "managing_agency_name",
            "managing_subagency_id",
            "subagency_acronym",
            "subagency_name",
            "channel_category_id",
            "channel_category_name",
            "channel_subcategory_id",
            "channel_subcategory_name",
            "channel_id",
            "channel_name",
            "dac_category_id",
            "dac_category_name",
            "dac_sector_code",
            "dac_sector_name",
            "dac_purpose_code",
            "dac_purpose_name",
            "usg_category_id",
            "usg_category_name",
            "usg_sector_id",
            "usg_sector_name",
            "funding_account_id",
            "funding_account_name",
            "funding_agency_id",
            "funding_agency_name",
            "funding_agency_acronym",
            "assistance_category_id",
            "assistance_category_name",
            "aid_type_group_id",
            "aid_type_group_name",
            "activity_id",
            "submission_id",
            "activity_name",
            "activity_description",
            "activity_project_number",
            "activity_start_date",
            "activity_end_date",
            "transaction_type_id",
            "transaction_type_name",
            "fiscal_year",
            "current_amount",
            "constant_amount",
            "run_id",
            "loaded_at_utc",
        ]

        for column in target_columns:
            if column not in frame.columns:
                frame[column] = None

        frame = frame[target_columns]
        buffer = StringIO()
        frame.to_csv(buffer, index=False, header=True)
        buffer.seek(0)

        raw_conn = self.engine.raw_connection()
        try:
            with raw_conn.cursor() as cursor:
                cursor.copy_expert(
                    """
                    COPY aid_ledger.stg_transactions (
                        country_id, country_code, country_name, region_id, region_name,
                        income_group_id, income_group_name, income_group_acronym,
                        managing_agency_id, managing_agency_acronym, managing_agency_name,
                        managing_subagency_id, subagency_acronym, subagency_name,
                        channel_category_id, channel_category_name,
                        channel_subcategory_id, channel_subcategory_name,
                        channel_id, channel_name, dac_category_id, dac_category_name,
                        dac_sector_code, dac_sector_name, dac_purpose_code, dac_purpose_name,
                        usg_category_id, usg_category_name, usg_sector_id, usg_sector_name,
                        funding_account_id, funding_account_name, funding_agency_id,
                        funding_agency_name, funding_agency_acronym, assistance_category_id,
                        assistance_category_name, aid_type_group_id, aid_type_group_name,
                        activity_id, submission_id, activity_name, activity_description,
                        activity_project_number, activity_start_date, activity_end_date,
                        transaction_type_id, transaction_type_name, fiscal_year,
                        current_amount, constant_amount, run_id, loaded_at_utc
                    )
                    FROM STDIN WITH (FORMAT CSV, HEADER TRUE, NULL '')
                    """,
                    buffer,
                )
            raw_conn.commit()
        finally:
            raw_conn.close()

    def load(self) -> None:
        bootstrap_schema(self.engine)

        with self.engine.begin() as connection:
            connection.execute(
                text(
                    """
                    TRUNCATE TABLE
                        aid_ledger.fact_assistance_transaction,
                        aid_ledger.dim_country,
                        aid_ledger.dim_managing_agency,
                        aid_ledger.dim_funding_agency,
                        aid_ledger.dim_usg_sector,
                        aid_ledger.reconciliation_api_totals,
                        aid_ledger.dq_reconciliation_results,
                        aid_ledger.stg_transactions,
                        aid_ledger.etl_run
                    """
                )
            )
            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.etl_run
                    (run_id, start_year, end_year, extracted_at_utc, source_url)
                    VALUES
                    (:run_id, :start_year, :end_year, :extracted_at_utc, :source_url)
                    """
                ),
                {
                    "run_id": self.run_id,
                    "start_year": self.start_year,
                    "end_year": self.end_year,
                    "extracted_at_utc": datetime.now(timezone.utc),
                    "source_url": "https://foreignassistance.gov/api/data-api/complete-data.json",
                },
            )

        for year in self.years:
            complete_path = RAW_DIR / RAW_COMPLETE_TEMPLATE.format(year=year)
            frame = pd.read_json(complete_path, lines=True, compression="gzip")
            frame = self._normalize_transactions_df(frame)
            self._copy_to_staging(frame)

        with self.engine.begin() as connection:
            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.dim_country (
                        country_id, country_code, country_name,
                        region_id, region_name,
                        income_group_id, income_group_name, income_group_acronym
                    )
                    SELECT DISTINCT
                        country_id, country_code, country_name,
                        region_id, region_name,
                        income_group_id, income_group_name, income_group_acronym
                    FROM aid_ledger.stg_transactions
                    WHERE country_id IS NOT NULL
                      AND run_id = :run_id
                    """
                ),
                {"run_id": self.run_id},
            )

            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.dim_managing_agency (
                        managing_agency_id, managing_agency_acronym, managing_agency_name
                    )
                    SELECT DISTINCT
                        managing_agency_id, managing_agency_acronym, managing_agency_name
                    FROM aid_ledger.stg_transactions
                    WHERE managing_agency_id IS NOT NULL
                      AND run_id = :run_id
                    """
                ),
                {"run_id": self.run_id},
            )

            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.dim_funding_agency (
                        funding_agency_id, funding_agency_acronym, funding_agency_name
                    )
                    SELECT DISTINCT
                        funding_agency_id, funding_agency_acronym, funding_agency_name
                    FROM aid_ledger.stg_transactions
                    WHERE funding_agency_id IS NOT NULL
                      AND run_id = :run_id
                    """
                ),
                {"run_id": self.run_id},
            )

            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.dim_usg_sector (
                        usg_sector_id, usg_sector_name, usg_category_id, usg_category_name
                    )
                    SELECT DISTINCT
                        usg_sector_id, usg_sector_name, usg_category_id, usg_category_name
                    FROM aid_ledger.stg_transactions
                    WHERE usg_sector_id IS NOT NULL
                      AND run_id = :run_id
                    """
                ),
                {"run_id": self.run_id},
            )

            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.fact_assistance_transaction (
                        run_id,
                        country_id,
                        managing_agency_id,
                        funding_agency_id,
                        usg_sector_id,
                        transaction_type_id,
                        transaction_type_name,
                        fiscal_year,
                        current_amount,
                        constant_amount,
                        activity_id,
                        activity_name,
                        activity_description,
                        activity_project_number,
                        activity_start_date,
                        activity_end_date,
                        funding_account_id,
                        funding_account_name,
                        assistance_category_id,
                        assistance_category_name,
                        aid_type_group_id,
                        aid_type_group_name,
                        dac_category_id,
                        dac_category_name,
                        dac_sector_code,
                        dac_sector_name,
                        dac_purpose_code,
                        dac_purpose_name,
                        submission_id,
                        loaded_at_utc
                    )
                    SELECT
                        :run_id,
                        country_id,
                        managing_agency_id,
                        funding_agency_id,
                        usg_sector_id,
                        transaction_type_id,
                        transaction_type_name,
                        fiscal_year,
                        current_amount,
                        constant_amount,
                        activity_id,
                        activity_name,
                        activity_description,
                        activity_project_number,
                        activity_start_date::date,
                        activity_end_date::date,
                        funding_account_id,
                        funding_account_name,
                        assistance_category_id,
                        assistance_category_name,
                        aid_type_group_id,
                        aid_type_group_name,
                        dac_category_id,
                        dac_category_name,
                        dac_sector_code,
                        dac_sector_name,
                        dac_purpose_code,
                        dac_purpose_name,
                        submission_id,
                        loaded_at_utc
                    FROM aid_ledger.stg_transactions
                    WHERE run_id = :run_id
                    """
                ),
                {"run_id": self.run_id},
            )

        self._run_validations()

    def _load_api_reconciliation_totals(self) -> None:
        rows: list[dict[str, Any]] = []
        for year in self.years:
            country_path = RAW_DIR / RAW_COUNTRY_TEMPLATE.format(year=year)
            country_data = json.loads(country_path.read_text(encoding="utf-8"))
            for row in country_data:
                rows.append(
                    {
                        "run_id": self.run_id,
                        "fiscal_year": int(row["fiscal_year"]),
                        "transaction_type_name": row["transaction_type_name"],
                        "current_amount": float(row["current_amount"]),
                    }
                )

        df = pd.DataFrame(rows)
        if df.empty:
            raise RuntimeError("No by-country reconciliation rows were loaded from raw data.")

        grouped = (
            df.groupby(["run_id", "fiscal_year", "transaction_type_name"], as_index=False)["current_amount"]
            .sum()
            .rename(columns={"current_amount": "official_amount"})
        )
        grouped.to_sql(
            "reconciliation_api_totals",
            self.engine,
            schema="aid_ledger",
            if_exists="append",
            index=False,
            method="multi",
        )

    def _run_validations(self) -> None:
        self._load_api_reconciliation_totals()

        with self.engine.begin() as connection:
            connection.execute(
                text(
                    """
                    INSERT INTO aid_ledger.dq_reconciliation_results (
                        run_id,
                        fiscal_year,
                        transaction_type_name,
                        loaded_amount,
                        official_amount,
                        difference_amount
                    )
                    SELECT
                        :run_id,
                        fact_totals.fiscal_year,
                        fact_totals.transaction_type_name,
                        fact_totals.loaded_amount,
                        api_totals.official_amount,
                        fact_totals.loaded_amount - api_totals.official_amount AS difference_amount
                    FROM (
                        SELECT
                            fiscal_year,
                            transaction_type_name,
                            SUM(current_amount)::numeric(18,2) AS loaded_amount
                        FROM aid_ledger.fact_assistance_transaction
                        WHERE run_id = :run_id
                        GROUP BY fiscal_year, transaction_type_name
                    ) AS fact_totals
                    INNER JOIN aid_ledger.reconciliation_api_totals api_totals
                        ON fact_totals.fiscal_year = api_totals.fiscal_year
                       AND fact_totals.transaction_type_name = api_totals.transaction_type_name
                       AND api_totals.run_id = :run_id
                    ORDER BY fact_totals.fiscal_year, fact_totals.transaction_type_name
                    """
                ),
                {"run_id": self.run_id},
            )

            row_counts = connection.execute(
                text(
                    """
                    SELECT table_name, row_count
                    FROM (
                        SELECT 'dim_country' AS table_name, COUNT(*)::bigint AS row_count FROM aid_ledger.dim_country
                        UNION ALL
                        SELECT 'dim_managing_agency', COUNT(*)::bigint FROM aid_ledger.dim_managing_agency
                        UNION ALL
                        SELECT 'dim_funding_agency', COUNT(*)::bigint FROM aid_ledger.dim_funding_agency
                        UNION ALL
                        SELECT 'dim_usg_sector', COUNT(*)::bigint FROM aid_ledger.dim_usg_sector
                        UNION ALL
                        SELECT 'fact_assistance_transaction', COUNT(*)::bigint FROM aid_ledger.fact_assistance_transaction
                    ) x
                    ORDER BY table_name
                    """
                )
            ).mappings().all()

            fiscal_year_coverage = connection.execute(
                text(
                    """
                    SELECT MIN(fiscal_year) AS min_fiscal_year, MAX(fiscal_year) AS max_fiscal_year
                    FROM aid_ledger.fact_assistance_transaction
                    """
                )
            ).mappings().one()

            reconciliation = connection.execute(
                text(
                    """
                    SELECT
                        fiscal_year,
                        transaction_type_name,
                        loaded_amount,
                        official_amount,
                        difference_amount
                    FROM aid_ledger.dq_reconciliation_results
                    WHERE run_id = :run_id
                    ORDER BY fiscal_year, transaction_type_name
                    """
                ),
                {"run_id": self.run_id},
            ).mappings().all()

        mismatches = [
            row
            for row in reconciliation
            if abs(float(row["difference_amount"])) > 0.01
        ]

        def _to_jsonable(value: Any) -> Any:
            if isinstance(value, Decimal):
                return float(value)
            return value

        report = {
            "run_id": self.run_id,
            "validated_at_utc": datetime.now(timezone.utc).isoformat(),
            "fiscal_year_coverage": {
                "min": int(fiscal_year_coverage["min_fiscal_year"]),
                "max": int(fiscal_year_coverage["max_fiscal_year"]),
            },
            "row_counts": [dict(row) for row in row_counts],
            "reconciliation_rows": [
                {key: _to_jsonable(val) for key, val in dict(row).items()}
                for row in reconciliation
            ],
            "reconciliation_passed": len(mismatches) == 0,
            "reconciliation_mismatch_count": len(mismatches),
        }

        (PROCESSED_DIR / VALIDATION_REPORT).write_text(json.dumps(report, indent=2), encoding="utf-8")

    def run(self) -> None:
        self.ensure_directories()
        if not self.skip_extract:
            self.extract()
        self.load()


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run the Aid Ledger ForeignAssistance.gov ETL pipeline.")
    parser.add_argument("--start-year", type=int, default=2010)
    parser.add_argument("--end-year", type=int, default=2026)
    parser.add_argument("--skip-extract", action="store_true")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if args.start_year > args.end_year:
        raise ValueError("--start-year must be less than or equal to --end-year")

    pipeline = AidLedgerPipeline(
        start_year=args.start_year,
        end_year=args.end_year,
        skip_extract=args.skip_extract,
    )
    pipeline.run()


if __name__ == "__main__":
    main()

