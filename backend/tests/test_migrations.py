import subprocess
import sys
from pathlib import Path

from sqlalchemy import create_engine, inspect

from app.db import Base
import app.models  # noqa: F401


def test_alembic_upgrade_creates_every_table(tmp_path):
    db = tmp_path / "m.db"
    root = Path(__file__).resolve().parents[1]
    env = {"DATABASE_URL": f"sqlite:///{db}", "JWT_SECRET": "x" * 40, "PATH": ""}
    r = subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=root, env=env, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    tables = set(inspect(create_engine(f"sqlite:///{db}")).get_table_names()) - {"alembic_version"}
    assert tables == set(Base.metadata.tables)
