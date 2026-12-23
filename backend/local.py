"""Shared by start.py and to_postgres.py: where the data lives on this PC.

Everything is kept in one folder outside the code, so a new build, a new branch
or a deleted checkout never touches it:

    studio-data/
      studio.db     the database (chats, projects, accounts, settings)
      files/        uploaded files
      server.env    this PC's secret keys, and optional server settings
      logs/         server.log: warnings and errors
      postgres/     exports made by to_postgres.py

It sits next to the project folder. Set NJ_DATA_DIR to keep it elsewhere.
Standard library only: this runs before the packages are installed.
"""

import base64
import hashlib
import os
import secrets
import subprocess
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parent
ROOT = BACKEND.parent
DATA = Path(os.environ.get("NJ_DATA_DIR") or ROOT.parent / "studio-data").expanduser().resolve()
SERVER_ENV = DATA / "server.env"
ACCOUNTS_ENV = ROOT / "flutter_app" / "dev_accounts.env"

# dev_accounts.env name -> backend name (LLM_* are the same in both)
_ACCOUNTS = {
    "ADMIN_EMAIL": "DEFAULT_ADMIN_EMAIL",
    "ADMIN_PASSWORD": "DEFAULT_ADMIN_PASSWORD",
    "USER_EMAIL": "DEFAULT_USER_EMAIL",
    "USER_PASSWORD": "DEFAULT_USER_PASSWORD",
}


def use_venv() -> None:
    """Re-runs this script inside backend/.venv, creating or updating it first."""
    venv = BACKEND / ".venv"
    python = venv / "bin" / "python"
    if Path(sys.prefix).resolve() == venv.resolve() or os.environ.get("NJ_NO_VENV"):
        return
    need = hashlib.sha256((BACKEND / "requirements.txt").read_bytes()).hexdigest()
    stamp = venv / "requirements.sha256"
    if not python.exists() or not stamp.exists() or stamp.read_text() != need:
        print("Installing the backend's Python packages (first time only) …", flush=True)
        if subprocess.run([sys.executable, "-m", "venv", str(venv)]).returncode:
            sys.exit("Couldn't create a Python environment. Run: sudo apt install python3-venv")
        if subprocess.run([str(python), "-m", "pip", "install", "-q", "-r", str(BACKEND / "requirements.txt")]).returncode:
            sys.exit("Installing the packages failed. Check the internet connection and try again.")
        stamp.write_text(need)
    os.execv(python, [str(python), *sys.argv])


def read_env(path: Path) -> dict[str, str]:
    if not path.exists():
        return {}
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            out[key.strip()] = value.strip()
    return out


def settings_env() -> dict[str, str]:
    """The backend's environment. Real environment > server.env > dev_accounts.env > defaults."""
    DATA.mkdir(parents=True, exist_ok=True, mode=0o700)
    if not SERVER_ENV.exists():
        fd = os.open(SERVER_ENV, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(
                "# This PC's server settings. Keep it private, and back it up with studio.db:\n"
                "# without KEY_ENCRYPTION_KEY the saved model API keys can't be read.\n"
                f"JWT_SECRET={secrets.token_urlsafe(48)}\n"
                f"KEY_ENCRYPTION_KEY={base64.urlsafe_b64encode(os.urandom(32)).decode()}\n"
                "# Where to_postgres.py --copy writes:\n"
                "# POSTGRES_URL=postgresql://nj_studio:PASSWORD@localhost:5432/nj_studio\n"
                "# To run the app on PostgreSQL instead of studio.db:\n"
                "# DATABASE_URL=postgresql://nj_studio:PASSWORD@localhost:5432/nj_studio\n"
            )
    accounts = read_env(ACCOUNTS_ENV)
    env = {"DATABASE_URL": f"sqlite:///{DATA / 'studio.db'}", "STORAGE_DIR": str(DATA / "files")}
    env |= {_ACCOUNTS.get(k, k): v for k, v in accounts.items() if k in _ACCOUNTS or k.startswith("LLM_")}
    env |= read_env(SERVER_ENV)
    return env | dict(os.environ)


def migrate(env: dict[str, str]) -> None:
    """Creates or updates the tables."""
    r = subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"], cwd=BACKEND, env=env, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"Updating the database failed:\n{r.stderr.strip()[-1500:]}")
