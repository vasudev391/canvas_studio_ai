import logging
from logging.handlers import RotatingFileHandler
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.exception_handlers import http_exception_handler
from fastapi.concurrency import run_in_threadpool
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy.engine import Engine
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.config import Settings, get_settings
from app.db import Base, make_engine, make_sessionmaker
from app.routers import admin, auth, collab, errors, llm, me, studio
from app.services import errors as error_log, llm_client


def _readable(exc: RequestValidationError) -> str:
    first = exc.errors()[0] if exc.errors() else {}
    field = ".".join(str(p) for p in first.get("loc", [])[1:]) or "input"
    return f"Check {field}: {first.get('msg', 'invalid value')}."


class _CatchCrashes:
    """The last stop before a bare 500: records the crash and answers in JSON.

    A plain ASGI wrapper on purpose. @app.middleware("http") can finish before
    the request's database session is closed, which leaves a transaction open.
    """

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        started = False

        async def watch(message):
            nonlocal started
            started = started or message["type"] == "http.response.start"
            await send(message)

        try:
            await self.app(scope, receive, watch)
        except Exception as e:  # noqa: BLE001
            ref = await run_in_threadpool(error_log.record_exception, Request(scope), e)
            if started:
                raise  # too late for another answer
            note = f" It was reported to the team (ref {ref})." if ref else ""
            await JSONResponse(status_code=500, content={"detail": f"Something went wrong on the server.{note}"})(scope, receive, send)


class _WebBuild(StaticFiles):
    """Browsers must re-check each file, or a new build keeps showing the old app."""

    async def check_config(self) -> None:
        """No build yet is a plain 404, not an error."""

    async def get_response(self, path, scope):
        if path.endswith(".map"):  # the source map is the source code; only the error log reads it
            raise StarletteHTTPException(404)
        return await super().get_response(path, scope)

    def file_response(self, *args, **kwargs):
        response = super().file_response(*args, **kwargs)
        response.headers["Cache-Control"] = "no-cache"
        return response


def create_app(settings: Settings | None = None, engine: Engine | None = None) -> FastAPI:
    settings = settings or get_settings()
    if not settings.jwt_secret or settings.jwt_secret == "CHANGE_ME":
        raise RuntimeError("Set JWT_SECRET in backend/.env (see .env.example).")
    engine = engine or make_engine(settings.database_url)

    app = FastAPI(title="NJ Canvas AI backend", version="0.1.0")
    app.state.settings = settings
    app.state.engine = engine
    app.state.sessionmaker = make_sessionmaker(engine)

    app.add_middleware(GZipMiddleware, minimum_size=1000, compresslevel=5)
    app.add_middleware(_CatchCrashes)  # added before CORS, so the app can read this answer too

    @app.exception_handler(StarletteHTTPException)
    async def _explained(request: Request, exc: StarletteHTTPException):
        if exc.status_code >= 500:
            await run_in_threadpool(error_log.record_failure, request, exc.status_code, str(exc.detail))
        return await http_exception_handler(request, exc)

    app.add_middleware(
        CORSMiddleware, allow_origins=settings.cors_origins, allow_credentials=False, allow_methods=["*"], allow_headers=["*"]
    )

    @app.exception_handler(RequestValidationError)
    async def _validation(_: Request, exc: RequestValidationError):
        return JSONResponse(status_code=422, content={"detail": _readable(exc)})

    key = settings.key_encryption_key or settings.jwt_secret
    app.state.llm = lambda provider, messages, temperature: llm_client.complete(provider, messages, temperature, key_secret=key)
    app.state.llm_probe = llm_client.probe

    for r in (auth.router, me.router, studio.router, llm.router, admin.router, collab.router, errors.router):
        app.include_router(r)

    @app.get("/api/health")
    def health():
        return {"ok": True, "app": "nj-canvas-ai"}

    if settings.web_dir:
        # Last, so /api and /docs win. The folder may appear later (first build).
        app.mount("/", _WebBuild(directory=settings.web_dir, html=True, check_dir=False))

    return app


def _log_to_file(path: str) -> None:
    """Warnings and errors, kept across restarts: at most 5 files of 2 MB."""
    if not path:
        return
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    handler = RotatingFileHandler(path, maxBytes=2_000_000, backupCount=4, encoding="utf-8")
    handler.setLevel(logging.WARNING)
    handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s"))
    logging.getLogger().addHandler(handler)
    logging.getLogger("uvicorn").addHandler(handler)  # uvicorn doesn't pass its log upwards


def _bootstrap() -> FastAPI:
    """Entry point for `uvicorn app.main:app`: creates tables if missing and seeds."""
    import app.models  # noqa: F401
    from app import jobs
    from app.seed import run
    from app.services import running

    settings = get_settings()
    _log_to_file(settings.log_file)
    engine = make_engine(settings.database_url)
    if settings.database_url.startswith("sqlite"):
        Base.metadata.create_all(engine)
    sessions = make_sessionmaker(engine)
    with sessions() as s:
        run(s, settings)
        running.end_interrupted(s)
    jobs.start(sessions, settings)
    return create_app(settings, engine)


def __getattr__(name: str):
    # Lazy so importing app.main in tests doesn't need a .env.
    if name == "app":
        globals()["app"] = built = _bootstrap()  # kept: it is asked for more than once
        return built
    raise AttributeError(name)
