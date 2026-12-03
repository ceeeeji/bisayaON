"""Run once before launching the updated API; safe to rerun for matching schema."""
import argparse
from sqlalchemy import inspect, text
from database import engine
from models import User, DocumentRecord, EmailOtpChallenge, UserSettings, ActivityLog, TranslationRecord

LEGACY = (User.__table__, DocumentRecord.__table__, EmailOtpChallenge.__table__)
NEW = (UserSettings.__table__, ActivityLog.__table__, TranslationRecord.__table__)

def verify(conn, tables):
    inspector = inspect(conn)
    for table in tables:
        columns = {c['name']: c for c in inspector.get_columns(table.name, schema='public')}
        expected = {c.name: c for c in table.columns}
        if columns.keys() != expected.keys():
            raise RuntimeError(f"Column mismatch in {table.name}; stop and review.")
        for name, col in expected.items():
            actual = columns[name]
            if str(actual['type'].compile(dialect=conn.dialect)).upper() != str(col.type.compile(dialect=conn.dialect)).upper() or actual['nullable'] != col.nullable:
                raise RuntimeError(f"Type/nullability mismatch in {table.name}.{name}; stop and review.")
        if inspector.get_pk_constraint(table.name, schema='public')['constrained_columns'] != [c.name for c in table.primary_key.columns]:
            raise RuntimeError(f"Primary key mismatch in {table.name}.")
        actual_fks = {(tuple(f['constrained_columns']), f['referred_table'], tuple(f['referred_columns']), (f.get('options') or {}).get('ondelete', 'NO ACTION').upper()) for f in inspector.get_foreign_keys(table.name, schema='public')}
        expected_fks = {(tuple(e.parent.name for e in f.elements), f.referred_table.name, tuple(e.column.name for e in f.elements), (f.ondelete or 'NO ACTION').upper()) for f in table.foreign_key_constraints}
        if actual_fks != expected_fks:
            raise RuntimeError(f"Foreign key mismatch in {table.name}.")
        actual_checks = {c['name'] for c in inspector.get_check_constraints(table.name, schema='public')}
        expected_checks = {c.name for c in table.constraints if c.__class__.__name__ == 'CheckConstraint'}
        if not expected_checks.issubset(actual_checks):
            raise RuntimeError(f"Missing check constraints in {table.name}.")
        indexes = inspector.get_indexes(table.name, schema='public')
        actual_indexes = {tuple(i['column_names']) for i in indexes}
        if not {tuple(c.name for c in i.columns) for i in table.indexes}.issubset(actual_indexes):
            raise RuntimeError(f"Missing indexes in {table.name}.")
        if table.name == 'users':
            unique = {tuple(i['column_names']) for i in indexes if i.get('unique')}
            unique |= {tuple(i['column_names']) for i in inspector.get_unique_constraints(table.name, schema='public')}
            if not {('username',), ('email',)}.issubset(unique):
                raise RuntimeError('Missing user uniqueness constraints.')

def migrate(expected_db):
    with engine.begin() as conn:
        conn.execute(text('SET LOCAL search_path TO public'))
        conn.execute(text('SELECT pg_advisory_xact_lock(728612603)'))
        actual_db = conn.execute(text('SELECT current_database()')).scalar_one()
        print('Database:', actual_db)
        if actual_db != expected_db:
            raise RuntimeError(f'Expected database {expected_db!r}, got {actual_db!r}; no tables created.')
        verify(conn, LEGACY)
        for table in NEW:
            table.create(conn, checkfirst=True)
        verify(conn, LEGACY + NEW)
    print('Migration committed. Six expected tables verified (columns, PKs, FKs, named checks, indexes).')

if __name__ == '__main__':
    try:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("--expected-db", default="bisayaON_db", help="Exact intended database name as shown in pgAdmin")
        migrate(parser.parse_args().expected_db)
    finally:
        engine.dispose()
