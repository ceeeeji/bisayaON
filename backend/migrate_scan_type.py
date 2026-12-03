"""Add scan type to the existing documents table without changing old records."""
import argparse

from sqlalchemy import text

from database import engine
from migrate_expansion import verify
from models import DocumentRecord


def migrate(expected_db: str) -> None:
    with engine.begin() as conn:
        conn.execute(text("SET LOCAL search_path TO public"))
        conn.execute(text("SELECT pg_advisory_xact_lock(728612603)"))
        actual_db = conn.execute(text("SELECT current_database()")).scalar_one()
        print("Database:", actual_db)
        if actual_db != expected_db:
            raise RuntimeError(
                f"Expected database {expected_db!r}, got {actual_db!r}; no changes made."
            )

        # No default/backfill: old scans have no recorded user choice.
        conn.execute(text(
            "ALTER TABLE public.documents "
            "ADD COLUMN IF NOT EXISTS scan_type VARCHAR(10) NULL"
        ))
        # Recreate the named constraint transactionally to ensure its definition
        # is correct even if a prior attempt created a different check.
        conn.execute(text(
            "ALTER TABLE public.documents "
            "DROP CONSTRAINT IF EXISTS documents_scan_type_check"
        ))
        conn.execute(text(
            "ALTER TABLE public.documents "
            "ADD CONSTRAINT documents_scan_type_check "
            "CHECK (scan_type IN ('signage', 'document'))"
        ))
        verify(conn, (DocumentRecord.__table__,))

    print("Migration committed. documents.scan_type verified.")


if __name__ == "__main__":
    try:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("--expected-db", default="bisayaON_db")
        migrate(parser.parse_args().expected_db)
    finally:
        engine.dispose()
