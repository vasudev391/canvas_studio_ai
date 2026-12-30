"""Tries the AI model on the same requirement files every time and writes down
how well it did, so that a new model, setting or design kit can be compared.

    python3 backend/quality_test.py                      the five built-in files
    python3 backend/quality_test.py --only Login         one of them
    python3 backend/quality_test.py --folder my_srs      your own .txt and .md files
    python3 backend/quality_test.py --project "NJ kit"   follow a project of the app

It uses the model that is active in the app, in a database of its own: no chat,
project or daily limit of the app changes. The model server is busy meanwhile.
The report and the screens go to studio-data/quality/."""

import argparse
import json
import os
import re
import secrets
import sys
import tempfile
import time
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

import local

if __name__ == "__main__":
    local.use_venv()


@dataclass
class Case:
    name: str
    text: str
    screens: list[str] = field(default_factory=list)  # the plan must have these
    words: list[str] = field(default_factory=list)  # the screens must show these


# Made up, so that the test can be shared. Nothing here is from a real document.
CASES = [
    Case("Login", "SRS 1. Login\n1.1 The user enters a 10 digit mobile number and presses Send OTP.\n1.2 The user enters the 6 digit OTP. A timer shows 30 seconds, then Resend OTP is enabled.\n1.3 A wrong OTP shows: Invalid OTP, please try again.\n1.4 A link opens Terms and Conditions.", ["login|otp|sign"], ["mobile", "OTP", "Resend", "Terms"]),
    Case("Loan", "SRS 2. Loan application\nScreen A, Loan form: loan amount (10,000 to 5,00,000), tenure in months, purpose (list: Education, Medical, Home), Calculate button.\nScreen B, EMI schedule: a table with month, EMI, principal, interest and balance. Total interest below the table. Apply button.", ["form|application", "emi|schedule"], ["amount", "tenure", "Education", "principal", "balance", "Apply"]),
    Case("Portfolio", "SRS 3. Portfolio summary\nTop: total value, invested value, gain in rupees and percent (green for gain, red for loss).\nBelow: list of schemes. Each row has scheme name, folio number, units, current value.\nTabs: Equity, Debt, Hybrid. A search box filters by scheme name.\nEmpty state: You have no investments yet.", ["portfolio"], ["invested", "folio", "units", "Equity", "Debt", "Hybrid", "search"]),
    Case("SIP", "SRS 4. New SIP\nStep 1 choose scheme. Step 2 amount (minimum 500), SIP date (1 to 28), number of instalments. Step 3 review all details as label and value rows, with an Edit link. Step 4 success message with a reference number.\nA progress bar shows the step.", ["sip|scheme|amount|step"], ["500", "date", "instalments", "Edit", "reference"]),
    Case("Service request", "SRS 5. Service requests\nScreen A, list: filter by status (Open, In progress, Closed); each card has request number, subject, date and status.\nScreen B, new request: category, subject, description, attach file, Submit.\nScreen C, details: status history as a timeline, and a box to add a comment.", ["list|requests", "new|create", "detail"], ["Open", "Closed", "category", "description", "attach", "Submit", "comment"]),
]


def from_folder(folder: Path) -> list[Case]:
    files = sorted(p for p in folder.glob("*") if p.suffix.lower() in (".txt", ".md")) if folder.is_dir() else []
    if not files:
        sys.exit(f"No .txt or .md files in {folder}. Save your Word or Excel files as text first.")
    return [Case(p.stem, p.read_text(encoding="utf-8", errors="replace")) for p in files]


def from_database(session, project: str | None) -> tuple[dict, tuple[str, dict] | None]:
    """The app's active model, and the design of the [project] with that name."""
    from sqlalchemy import select

    from app.models import DesignProfileRow, LlmProviderRow, Project
    from app.services import outside

    p = session.scalar(select(LlmProviderRow).where(LlmProviderRow.is_active.is_(True), LlmProviderRow.owner_id.is_(None)))
    if p is None:
        sys.exit("No shared AI model is active in the app. Choose one in Admin > AI models first.")
    if p.kind in outside.SERVICES and not outside.allowed(session):
        sys.exit(outside.OFF)
    model = {k: getattr(p, k) for k in ("name", "kind", "base_url", "model", "api_key_encrypted", "settings_json")}
    if not project:
        return model, None
    rows = session.execute(select(Project.name, DesignProfileRow.profile_json).join(DesignProfileRow, DesignProfileRow.project_id == Project.id).where(Project.deleted_at.is_(None)).order_by(Project.created_at.desc())).all()
    for name, profile in rows:
        if name.lower() == project.lower():
            return model, (name, profile)
    sys.exit(f"There is no project called {project}. The app has: {', '.join(sorted({n for n, _ in rows})) or 'none'}")


def run(cases: list[Case], model: dict, out: Path, *, reference: tuple[str, dict] | None = None, key_secret: str = "", llm=None, say=print) -> dict:
    from fastapi.testclient import TestClient

    from app.config import Settings
    from app.db import Base, make_engine, make_sessionmaker
    from app.main import create_app
    from app.models import LlmProviderRow, UsagePlan
    from app.seed import run as seed
    from app.services import app_settings

    folder = out / f"{datetime.now():%Y%m%d-%H%M%S-%f}"
    folder.mkdir(parents=True, mode=0o700)
    last = _last(out, folder, cases)
    password = secrets.token_urlsafe(24)
    done = []
    with tempfile.TemporaryDirectory(prefix="nj-quality-") as tmp:
        settings = Settings(
            database_url=f"sqlite:///{tmp}/test.db", storage_dir=f"{tmp}/files", jwt_secret=secrets.token_urlsafe(48), key_encryption_key=key_secret,
            default_admin_email="quality@example.com", default_admin_password=password, default_user_email="", default_user_password="", llm_api_url="", _env_file=None,
        )
        engine = make_engine(settings.database_url)
        Base.metadata.create_all(engine)
        with make_sessionmaker(engine)() as s:
            seed(s, settings)
            plan = s.query(UsagePlan).filter_by(is_default=True).one()
            plan.daily_generations = plan.monthly_generations = 100000
            s.add(LlmProviderRow(**model, is_active=True))
            app_settings.put(s, "outside_models", True, None)  # from_database checked it in the real app
            s.commit()
        app = create_app(settings=settings, engine=engine)
        with TestClient(app) as client:
            if llm is not None:
                app.state.llm = llm
            token = client.post("/api/auth/login", json={"email": "quality@example.com", "password": password, "as_admin": True}).json()["access"]
            client.headers["Authorization"] = f"Bearer {token}"
            project = client.post("/api/projects", json={"name": reference[0], "profile": reference[1]}).json()["id"] if reference else None
            for case in cases:
                say(f"{case.name} …")
                result = _one(client, case, project, reference, folder)
                done.append(result)
                say(f"  {_score(result)} of {len(result['checks'])} checks passed in {result['seconds']} s" + (f" · {result['error']}" if result["error"] else ""))
        engine.dispose()
    result = {
        "folder": folder.name, "model": model["model"], "reference": reference[0] if reference else "",
        "passed": sum(map(_score, done)), "of": sum(len(c["checks"]) for c in done), "seconds": round(sum(c["seconds"] for c in done), 1), "cases": done,
    }
    (folder / "results.json").write_text(json.dumps(result, indent=2, ensure_ascii=False), encoding="utf-8")
    (folder / "report.md").write_text(_report(result, last), encoding="utf-8")
    return result


def _one(client, case: Case, project: str | None, reference, folder: Path) -> dict:
    from app.services import design_check

    began = time.perf_counter()
    checks = {"plan": False, "screens": False, "few questions": False, "built": False, "finished": False, "words": False}
    out = {"name": case.name, "checks": checks, "missing": [], "design": [], "error": "", "seconds": 0.0}
    if reference:
        checks["design"] = False
    chat = client.post("/api/chats", json={"title": case.name, "project_id": project, "input": "srs"}).json()["id"]
    r = client.post("/api/plan-ui", json={"chat_id": chat, "prompt": "Make the screens of this document.", "files": [{"name": f"{case.name}.txt", "mime": "text/plain", "text": case.text}]})
    plan = r.json().get("plan") if r.status_code == 200 else None
    if plan:
        said = json.dumps([plan.get("screens") or [], plan.get("summary"), plan.get("sections")]).lower()
        checks["plan"], checks["few questions"] = True, len(plan.get("questions") or []) <= 3
        checks["screens"] = all(re.search(s, said) for s in case.screens)
        r = client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "", "plan_message_id": r.json()["message_id"], "answers": [(q.get("options") or [""])[0] for q in plan.get("questions") or []]})
    html = ((r.json().get("revision") or {}) if plan and r.status_code == 200 else {}).get("html") or ""
    if html:
        file = re.sub(r"[^\w -]", "_", case.name)
        (folder / f"{file}.html").write_text(html, encoding="utf-8")
        text = html.lower()
        out["missing"] = [w for w in case.words if w.lower() not in text]
        checks["built"], checks["finished"] = True, text.rstrip().endswith("</html>") and "<body" in text
        checks["words"] = not out["missing"]
        if reference:
            out["design"] = design_check.check(html, reference[1])
            checks["design"] = not out["design"]
    else:
        body = r.json()
        out["error"] = str(body.get("detail") or body.get("reply") or "No screen came back.")[:400]
    out["seconds"] = round(time.perf_counter() - began, 1)
    return out


def _score(case: dict) -> int:
    return sum(case["checks"].values())


def _last(out: Path, now: Path, cases: list[Case]) -> dict | None:
    """The newest earlier run with one of these cases."""
    for f in sorted(out.glob("*/results.json"), reverse=True):
        try:
            result = json.loads(f.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if f.parent != now and {c.name for c in cases} & {c["name"] for c in result["cases"]}:
            return result
    return None


def _report(result: dict, last: dict | None) -> str:
    from app.services.design_check import told

    before = {c["name"]: c for c in (last or {}).get("cases", [])}
    lines = [
        "# AI model test", "",
        f"- Model: {result['model']}", f"- Follows: {result['reference'] or 'no project'}",
        f"- Passed: {result['passed']} of {result['of']} checks in {result['seconds']} s",
    ]
    if last:
        lines.append(f"- Last time: {last['passed']} of {last['of']} with {last['model']}" + (f", following {last['reference']}" if last["reference"] else ""))
    lines += ["", "| File | Passed | Not passed | Compared with last time | Seconds |", "|---|---|---|---|---|"]
    for c in result["cases"]:
        old = before.get(c["name"], {}).get("checks", {})
        better = [k for k, v in c["checks"].items() if v and old.get(k) is False]
        worse = [k for k, v in c["checks"].items() if not v and old.get(k)]
        change = "; ".join(filter(None, [f"better: {', '.join(better)}" if better else "", f"worse: {', '.join(worse)}" if worse else ""])) or ("same" if old else "first time")
        lines.append(f"| {c['name']} | {_score(c)} of {len(c['checks'])} | {', '.join(k for k, v in c['checks'].items() if not v) or '–'} | {change} | {c['seconds']} |")
    for c in result["cases"]:
        notes = ([f"Error: {c['error']}"] if c["error"] else []) + ([f"Words not found: {', '.join(c['missing'])}"] if c["missing"] else [])
        notes += [f"Not in the design: {i['kind']} {i['value']} ({i['count']}×), {told(i)}" for i in c["design"][:10]]
        if notes:
            lines += ["", f"## {c['name']}", "", *[f"- {n}" for n in notes]]
    return "\n".join(lines) + "\n\nThe checks find missing parts, not taste. Open the .html files too.\n"


def main() -> None:
    p = argparse.ArgumentParser(description="Test the active AI model on the same files every time.")
    p.add_argument("--only", help="the name of one file")
    p.add_argument("--folder", type=Path, help="your own .txt and .md files instead of the built-in ones")
    p.add_argument("--project", help="the name of a project in the app that the screens must follow")
    a = p.parse_args()
    cases = from_folder(a.folder) if a.folder else CASES
    if a.only:
        cases = [c for c in cases if c.name.lower() == a.only.lower()] or sys.exit(f"There is no file called {a.only}. There are: {', '.join(c.name for c in cases)}")

    env = local.settings_env()
    os.chdir(local.BACKEND)
    from sqlalchemy.orm import Session

    from app.config import Settings
    from app.db import make_engine

    url = Settings(database_url=env["DATABASE_URL"], _env_file=None).database_url
    if url.startswith("sqlite:///") and not Path(url.removeprefix("sqlite:///")).exists():
        sys.exit("The app has no database yet. Start the app once and add your AI model.")
    engine = make_engine(url)
    with Session(engine) as s:
        model, reference = from_database(s, a.project)
    engine.dispose()
    print(f"Testing {model['model']} with {len(cases)} file{'' if len(cases) == 1 else 's'}. This can take many minutes.")
    result = run(cases, model, local.DATA / "quality", reference=reference, key_secret=env.get("KEY_ENCRYPTION_KEY") or env.get("JWT_SECRET", ""))
    print(f"\n{result['passed']} of {result['of']} checks passed. Report: {local.DATA / 'quality' / result['folder'] / 'report.md'}")


if __name__ == "__main__":
    main()
