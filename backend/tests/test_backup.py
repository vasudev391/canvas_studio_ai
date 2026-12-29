"""One copy of the database a day, and a way back."""

import sqlite3
from contextlib import closing
from datetime import UTC, datetime, timedelta

import pytest

import local
import restore_backup
from app.services import backup

NOW = datetime(2026, 12, 30, 5, 0, tzinfo=UTC)


def make(path, value):
    with closing(sqlite3.connect(path)) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("CREATE TABLE IF NOT EXISTS t (v TEXT)")
        db.execute("DELETE FROM t")
        db.execute("INSERT INTO t VALUES (?)", [value])
        db.commit()


def value(path):
    with closing(sqlite3.connect(path)) as db:
        return db.execute("SELECT v FROM t").fetchone()[0]


def test_one_copy_a_day_and_the_last_seven_stay(tmp_path):
    db = tmp_path / "studio.db"
    make(db, "first")
    url = f"sqlite:///{db}"
    copy = backup.daily(url, NOW, "Asia/Kolkata")
    assert copy == tmp_path / "backups" / "daily-2026-12-30.db" and value(copy) == "first"
    assert copy.stat().st_mode & 0o777 == 0o600
    make(db, "later")
    assert backup.daily(url, NOW + timedelta(hours=2), "Asia/Kolkata") is None and value(copy) == "first"
    (tmp_path / "backups" / "studio-20261201-000000.db").write_text("made by an update")
    for d in range(1, 10):
        backup.daily(url, NOW + timedelta(days=d), "Asia/Kolkata")
    left = sorted(p.name for p in (tmp_path / "backups").iterdir())
    assert left == [f"daily-2027-01-0{d}.db" for d in range(2, 9)] + ["studio-20261201-000000.db"]


def test_a_copy_is_whole_while_somebody_is_writing(tmp_path):
    db = tmp_path / "studio.db"
    make(db, "saved")
    with closing(sqlite3.connect(db)) as writer:
        writer.execute("UPDATE t SET v = 'half done'")
        assert value(backup.daily(f"sqlite:///{db}", NOW, "Asia/Kolkata")) == "saved"
        writer.rollback()


def test_other_databases_and_a_missing_one_are_left_alone(tmp_path):
    assert backup.daily("postgresql+psycopg://u:p@h/db", NOW, "Asia/Kolkata") is None
    assert backup.daily("sqlite://", NOW, "Asia/Kolkata") is None
    assert backup.daily(f"sqlite:///{tmp_path}/none.db", NOW, "Asia/Kolkata") is None
    assert list(tmp_path.iterdir()) == []


def test_going_back_keeps_what_was_there(tmp_path, monkeypatch):
    monkeypatch.setattr(local, "DATA", tmp_path)
    db = tmp_path / "studio.db"
    make(db, "good")
    copy = backup.daily(f"sqlite:///{db}", NOW, "Asia/Kolkata")
    make(db, "bad")
    kept = restore_backup.restore(copy.name)
    assert value(db) == "good" and value(kept) == "bad"
    assert not (tmp_path / "studio.db-wal").exists()
    with pytest.raises(SystemExit, match="daily-2026-12-30.db"):  # says which there are
        restore_backup.restore("daily-1999-01-01.db")
    with pytest.raises(SystemExit):
        restore_backup.restore("../studio.db")


def test_not_while_the_app_is_running(tmp_path, monkeypatch):
    monkeypatch.setattr(local, "DATA", tmp_path)
    db = tmp_path / "studio.db"
    make(db, "good")
    copy = backup.daily(f"sqlite:///{db}", NOW, "Asia/Kolkata")
    with closing(sqlite3.connect(db)) as app:
        app.execute("SELECT * FROM t").fetchall()
        with pytest.raises(SystemExit, match="Stop the app"):
            restore_backup.restore(copy.name)
    assert value(db) == "good"
