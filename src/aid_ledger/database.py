from __future__ import annotations

from pathlib import Path
from urllib.parse import quote_plus

from sqlalchemy import create_engine, text
from sqlalchemy.engine import Engine

from aid_ledger.config import SQL_DIR, Settings


def create_pg_engine(settings: Settings) -> Engine:
    password = quote_plus(settings.db_password)
    conn_str = (
        f"postgresql+psycopg2://{settings.db_user}:{password}"
        f"@{settings.db_host}:{settings.db_port}/{settings.db_name}"
    )
    return create_engine(conn_str, future=True)


def run_sql_file(engine: Engine, sql_file: Path) -> None:
    sql_text = sql_file.read_text(encoding="utf-8")
    with engine.begin() as connection:
        connection.execute(text(sql_text))


def bootstrap_schema(engine: Engine) -> None:
    run_sql_file(engine, SQL_DIR / "schema.sql")

