"""Takes the data in studio.db to PostgreSQL. studio.db is only read, never changed.

    python3 backend/to_postgres.py
        Writes one .sql file (tables + data) to studio-data/postgres/.
        Import it into an EMPTY database:  psql "postgresql://…" -f studio-….sql

    python3 backend/to_postgres.py --copy
        Writes straight into the database in POSTGRES_URL (studio-data/server.env).
        Refuses if it already holds data; --replace deletes that data first.

Both run in one transaction: everything arrives, or nothing does. Uploaded files
are not in the database: copy studio-data/files/ to the server's STORAGE_DIR.
"""

import argparse
import json
import os
import subprocess
import sys
from datetime import UTC, datetime
from pathlib import Path

import local


def literal(value, column) -> str:
    """One value as PostgreSQL text."""
    from psycopg import sql
    from sqlalchemy import JSON

    if isinstance(column.type, JSON) and (value is not None or not column.nullable):
        value = json.dumps(value, ensure_ascii=False)
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, datetime):
        value = (value if value.tzinfo else value.replace(tzinfo=UTC)).isoformat()  # SQLite drops the zone; it is UTC
    if isinstance(value, str):
        limit = getattr(column.type, "length", None)
        if limit and len(value) > limit:
            raise ValueError(f"{column.table.name}.{column.name} has a value of {len(value)} characters; PostgreSQL allows {limit}.")
        value = value.replace("\x00", "")  # PostgreSQL can't store NUL
    return sql.Literal(value).as_string(None).strip()


def data_sql(connection) -> tuple[list[str], dict[str, int], list[str]]:
    """INSERT statements in an order that satisfies the links, row counts, and notes.

    SQLite doesn't check links between tables; PostgreSQL does. A dangling
    optional link is cleared; a row whose required parent is gone is left out.
    Both are reported.
    """
    from sqlalchemy import select

    import app.models  # noqa: F401  (registers tables)
    from app.db import Base

    statements, counts, notes, kept = [], {}, [], {}
    for table in Base.metadata.sorted_tables:
        rows = [dict(r) for r in connection.execute(select(table)).mappings()]
        pk = next(iter(table.primary_key.columns)).name
        links = [(c, fk.column.table) for c in table.columns for fk in c.foreign_keys]
        cleared = 0

        def broken(row, column, parent, ids):
            return row[column.name] is not None and row[column.name] not in (ids if parent is table else kept[parent.name])

        ids = {r[pk] for r in rows}
        total = len(rows)
        rows = [r for r in rows if not any(not c.nullable and broken(r, c, parent, ids) for c, parent in links)]
        ids = {r[pk] for r in rows}
        for row in rows:
            for c, parent in links:
                if c.nullable and broken(row, c, parent, ids):
                    row[c.name] = None
                    cleared += 1
        if total > len(rows):
            notes.append(f"{table.name}: left out {total - len(rows)} row(s) whose parent record no longer exists")
        if cleared:
            notes.append(f"{table.name}: cleared {cleared} link(s) to records that no longer exist")
        kept[table.name], counts[table.name] = ids, len(rows)

        # Links to the same table (a reply's parent) are set once all its rows exist.
        own = [c for c, parent in links if parent is table]
        names = ", ".join(f'"{c.name}"' for c in table.columns)
        later = []
        for row in rows:
            values = ", ".join("NULL" if c in own else literal(row[c.name], c) for c in table.columns)
            statements.append(f'INSERT INTO "{table.name}" ({names}) VALUES ({values});')
            for c in own:
                if row[c.name] is not None:
                    key = table.columns[pk]
                    later.append(f'UPDATE "{table.name}" SET "{c.name}" = {literal(row[c.name], c)} WHERE "{pk}" = {literal(row[pk], key)};')
        statements += later
    return statements, counts, notes


def schema_sql(env: dict[str, str]) -> str:
    """The migrations as PostgreSQL text, without their own BEGIN/COMMIT."""
    env = env | {"DATABASE_URL": "postgresql://localhost/unused"}
    r = subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head", "--sql"], cwd=local.BACKEND, env=env, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"Couldn't make the table definitions:\n{r.stderr.strip()[-1500:]}")
    return "\n".join(line for line in r.stdout.splitlines() if line.strip() not in ("BEGIN;", "COMMIT;"))


def copy(url: str, env: dict[str, str], statements: list[str], counts: dict[str, int], replace: bool) -> None:
    import psycopg

    names = list(counts)
    with psycopg.connect(url) as pg:  # commits at the end, rolls back on any error
        existing = {r[0] for r in pg.execute("SELECT tablename FROM pg_tables WHERE schemaname = current_schema()")}
        if "alembic_version" in existing:
            have = pg.execute("SELECT version_num FROM alembic_version").fetchall()
            want = _head()
            if have != [(want,)]:
                sys.exit("Its tables are from another version. Start the backend on it once to update them, then try again.")
            used = [n for n in names if pg.execute(f'SELECT EXISTS (SELECT 1 FROM "{n}")').fetchone()[0]]
            if used and not replace:
                sys.exit(f"That database already holds data ({', '.join(used)}). Nothing was changed.\nTo delete it and copy again, add --replace.")
            pg.execute("TRUNCATE " + ", ".join(f'"{n}"' for n in names))
        elif existing & set(names):
            sys.exit("That database has tables with the same names from something else. Use an empty database.")
        else:
            pg.execute(schema_sql(env))
        for s in statements:
            pg.execute(s)
        for n, want in counts.items():
            got = pg.execute(f'SELECT count(*) FROM "{n}"').fetchone()[0]
            if got != want:
                raise RuntimeError(f"{n}: expected {want} rows, found {got}. Nothing was saved.")


def _head() -> str:
    from alembic.config import Config
    from alembic.script import ScriptDirectory

    cfg = Config()
    cfg.set_main_option("script_location", str(local.BACKEND / "alembic").replace("%", "%%"))
    return ScriptDirectory.from_config(cfg).get_current_head()


def main() -> None:
    p = argparse.ArgumentParser(description="Copy studio.db to PostgreSQL.")
    p.add_argument("--copy", action="store_true", help="write into POSTGRES_URL instead of making a .sql file")
    p.add_argument("--replace", action="store_true", help="with --copy: delete what that database holds first")
    p.add_argument("--out", type=Path, help="where to write the .sql file")
    a = p.parse_args()
    if a.replace and not a.copy:
        p.error("--replace only works with --copy")

    db = local.DATA / "studio.db"
    if not db.exists():
        sys.exit(f"No database yet at {db}. Start the app once first.")
    local.use_venv()
    env = local.settings_env()
    local.migrate(env | {"DATABASE_URL": f"sqlite:///{db}"})

    from sqlalchemy import create_engine

    with create_engine(f"sqlite:///{db}").connect() as c:
        c.exec_driver_sql("BEGIN")  # one consistent picture, even if the app is running
        try:
            statements, counts, notes = data_sql(c)
        except ValueError as e:
            sys.exit(f"{e} Nothing was written.")
    for note in notes:
        print("Note:", note)
    filled = ", ".join(f"{n} {k}" for k, n in counts.items() if n)

    if a.copy:
        url = env.get("POSTGRES_URL", "")
        if not url:
            sys.exit(f"Set POSTGRES_URL in {local.SERVER_ENV} first.")
        import psycopg

        try:
            copy(url.replace("postgresql+psycopg://", "postgresql://"), env, statements, counts, a.replace)
        except (psycopg.Error, RuntimeError) as e:
            sys.exit(f"PostgreSQL said: {e}\nNothing was changed there.")
        print(f"Copied to PostgreSQL: {filled}.")
    else:
        out = a.out or local.DATA / "postgres" / f"studio-{datetime.now():%Y%m%d-%H%M%S}.sql"
        out.parent.mkdir(parents=True, exist_ok=True)
        text = "\n".join(["BEGIN;", "SET LOCAL client_encoding = 'UTF8';", schema_sql(env), *statements, "COMMIT;", ""])
        # Password hashes are inside, so only this user may read it.
        with os.fdopen(os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
            f.write(text)
        print(f"Exported: {filled}.\nFile: {out}\nImport into an empty database:\n  psql \"postgresql://USER@SERVER:5432/DBNAME\" -v ON_ERROR_STOP=1 -f \"{out}\"")
    print(f"Uploaded files are separate: copy {local.DATA / 'files'} to the server's STORAGE_DIR.")


if __name__ == "__main__":
    main()
