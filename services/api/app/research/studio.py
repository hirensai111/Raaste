"""Single-machine editor for development. Never mounted on the production API."""
import asyncio
import secrets
from contextlib import asynccontextmanager, suppress
from pathlib import Path

import uvicorn
from fastapi import FastAPI, Request
from fastapi.responses import FileResponse, JSONResponse
from fastapi.routing import APIRoute
from starlette.middleware.trustedhost import TrustedHostMiddleware

from app.api.v1.endpoints import research
from app.config import settings
from app.research.auth import Member, member
from app.research.discovery import FIELDS
from app.research.store import LocalStore, get_store
from app.research.worker import work

STATIC = Path(__file__).with_name("studio")
PORT = 8198
BASE = "/api/v1/research"


def require_local():
    if (settings.app_env.lower() not in ("development", "test") or not settings.research_local_db
            or settings.ai_provider != "ollama" or settings.research_check_places
            or not isinstance(get_store(), LocalStore)):
        raise RuntimeError("The desktop editor needs development mode, Ollama, RESEARCH_LOCAL_DB "
                           "and RESEARCH_CHECK_PLACES=false. It cannot connect to production.")


def create_studio():
    require_local()
    session = secrets.token_urlsafe(32)

    @asynccontextmanager
    async def lifespan(app):
        task = asyncio.create_task(work(once=False))
        try:
            yield
        finally:
            task.cancel()
            with suppress(asyncio.CancelledError):
                await task

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1"])

    @app.middleware("http")
    async def local_only(request: Request, call_next):
        # Only permit the loopback browser on this computer. A remote site
        # cannot load the API in a frame or use a simple cross-origin POST.
        if (not request.client or request.client.host != "127.0.0.1"
                or request.headers.get("host") != f"127.0.0.1:{PORT}"
                or request.headers.get("sec-fetch-site", "none") not in {"none", "same-origin"}
                and request.url.path != "/"):
            return JSONResponse({"detail": "Open the local editor directly."}, 403)
        if request.url.path.startswith(BASE):
            if (not secrets.compare_digest(request.cookies.get("raaste_local", ""), session)
                    or request.headers.get("x-raaste-studio") != "local"
                    or request.method == "POST" and request.headers.get("origin") != f"http://127.0.0.1:{PORT}"):
                return JSONResponse({"detail": "Reopen the desktop editor to continue."}, 403)
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'; object-src 'none'"
        )
        response.headers["Referrer-Policy"] = "no-referrer"
        if request.url.path == "/":
            response.set_cookie("raaste_local", session, httponly=True, samesite="strict")
        return response

    # Desktop preview has no connection to accounts, reports or planning.
    app.dependency_overrides[member] = lambda: Member("local-editor", True, "")
    for route in research.router.routes:
        if isinstance(route, APIRoute) and (route.path == "/runs" or route.path.startswith("/runs/")
                                           or route.path in {"/catalog", "/catalog/{slug}"}):
            app.add_api_route(BASE + route.path, route.endpoint, methods=list(route.methods),
                              status_code=route.status_code)

    @app.get(BASE + "/config")
    async def config():
        return {"model": settings.ollama_model, "fields": FIELDS}

    @app.get("/")
    async def home():
        return FileResponse(STATIC / "index.html")

    @app.get("/studio.css")
    async def style():
        return FileResponse(STATIC / "studio.css", media_type="text/css")

    @app.get("/studio.js")
    async def script():
        return FileResponse(STATIC / "studio.js", media_type="application/javascript")

    return app


if __name__ == "__main__":
    uvicorn.run(create_studio(), host="127.0.0.1", port=PORT, proxy_headers=False, access_log=False)
